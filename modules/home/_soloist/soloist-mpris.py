"""soloist-mpris: expose Spotify Soloist as an MPRIS media player.

Soloist is headless and has no MPRIS of its own, only a WebSocket API
(--ws addr:port). This bridge follows its `playback_state` events and
publishes org.mpris.MediaPlayer2.soloist on the session bus, so bars,
playerctl and media keys see it like any other player; MPRIS calls are
sent back as Soloist commands.

The bus name is held only while Soloist has something loaded, so an idle
Soloist doesn't show up as an empty player (and get picked over real ones).

Usage: soloist-mpris WS_URL   (e.g. ws://127.0.0.1:5770)
"""

import asyncio
import json
import logging
import sys
import time

import websockets
from dbus_fast import PropertyAccess, Variant
from dbus_fast.aio import MessageBus
from dbus_fast.service import ServiceInterface, dbus_property, method, signal

BUS_NAME = "org.mpris.MediaPlayer2.soloist"
OBJ_PATH = "/org/mpris/MediaPlayer2"
NO_TRACK = "/org/mpris/MediaPlayer2/TrackList/NoTrack"

log = logging.getLogger("soloist-mpris")


def now_ms():
    return time.time() * 1000


class State:
    """The latest playback_state, plus the derived values MPRIS wants."""

    def __init__(self):
        self.msg = {}

    @property
    def item(self):
        return self.msg.get("item") or None

    @property
    def status(self):
        s = self.msg.get("status", "")
        if not self.item:
            return "Stopped"
        return {"playing": "Playing", "paused": "Paused"}.get(s, "Stopped")

    def actions(self):
        return self.msg.get("available_actions") or {}

    def position_us(self):
        p = self.msg.get("position") or {}
        pos = p.get("position_ms", 0)
        if self.status == "Playing" and p.get("timestamp_ms"):
            pos += (now_ms() - p["timestamp_ms"]) * p.get("speed", 1)
        length = self.length_ms()
        if length:
            pos = min(pos, length)
        return int(max(0, pos) * 1000)

    def length_ms(self):
        it = self.item or {}
        pb = (it.get("decorations") or {}).get("playback") or it.get("playback") or {}
        return pb.get("duration_ms", 0)

    def track_id(self):
        uri = (self.item or {}).get("uri", "")
        if not uri:
            return NO_TRACK
        # Object paths allow only [A-Za-z0-9_].
        safe = "".join(c if c.isalnum() else "_" for c in uri)
        return "/org/mpris/MediaPlayer2/soloist/" + safe

    def metadata(self):
        it = self.item
        if not it:
            return {"mpris:trackid": Variant("o", NO_TRACK)}
        d = it.get("decorations") or {}
        md = {
            "mpris:trackid": Variant("o", self.track_id()),
            "xesam:title": Variant("s", (d.get("identity") or {}).get("name", "")),
        }
        artists = [
            ((c.get("entity") or {}).get("decorations") or {}).get("identity", {}).get("name", "")
            for c in d.get("creators") or []
        ]
        artists = [a for a in artists if a]
        if artists:
            md["xesam:artist"] = Variant("as", artists)
        album = (((d.get("parent") or {}).get("entity") or {}).get("decorations") or {}).get("identity", {}).get("name")
        if album:
            md["xesam:album"] = Variant("s", album)
        covers = {c.get("size"): c.get("url") for c in (d.get("visual_identity") or {}).get("cover") or []}
        art = covers.get("large") or covers.get("xlarge") or covers.get("default") or covers.get("small")
        if art:
            md["mpris:artUrl"] = Variant("s", art)
        if self.length_ms():
            md["mpris:length"] = Variant("x", int(self.length_ms() * 1000))
        uri = it.get("uri", "")
        parts = uri.split(":")
        if len(parts) == 3 and parts[0] == "spotify":
            md["xesam:url"] = Variant("s", f"https://open.spotify.com/{parts[1]}/{parts[2]}")
        return md

    def loop_status(self):
        r = (self.msg.get("options") or {}).get("repeat", "off")
        return {"track": "Track", "context": "Playlist"}.get(r, "None")

    def shuffle(self):
        return bool((self.msg.get("options") or {}).get("shuffle", False))

    def volume(self):
        return max(0.0, min(1.0, self.msg.get("volume", 0) / 100))


class Bridge:
    def __init__(self, ws_url):
        self.ws_url = ws_url
        self.state = State()
        self.ws = None
        self.bus = None
        self.owned = False
        self.root = Root(self)
        self.player = Player(self)

    async def send(self, command, **args):
        if self.ws is None:
            return
        try:
            await self.ws.send(json.dumps({"type": "command", "command": command, **args}))
        except websockets.ConnectionClosed:
            pass

    async def set_owned(self, want):
        if want == self.owned:
            return
        if want:
            await self.bus.request_name(BUS_NAME)
        else:
            await self.bus.release_name(BUS_NAME)
        self.owned = want
        log.info("%s %s", "published" if want else "released", BUS_NAME)

    async def apply(self, msg):
        old = State()
        old.msg = self.state.msg
        self.state.msg = msg
        s = self.state
        changed = {}
        if s.metadata() != old.metadata():
            changed["Metadata"] = s.metadata()
        for prop, fn in (
            ("PlaybackStatus", State.status.fget),
            ("LoopStatus", State.loop_status),
            ("Shuffle", State.shuffle),
            ("Volume", State.volume),
        ):
            if fn(s) != fn(old):
                changed[prop] = fn(s)
        caps = ("CanGoNext", "CanGoPrevious", "CanPlay", "CanPause", "CanSeek")
        for c in caps:
            if self.player.capability(c, s) != self.player.capability(c, old):
                changed[c] = self.player.capability(c, s)
        if changed:
            self.player.emit_properties_changed(changed)
        # A position that doesn't follow from the last one (a seek, or a new
        # track) is announced, since MPRIS clients extrapolate otherwise.
        expected = old.position_us() if old.msg else None
        if expected is None or abs(s.position_us() - expected) > 1_500_000 or "Metadata" in changed:
            self.player.Seeked(s.position_us())
        await self.set_owned(s.item is not None)

    async def run(self):
        self.bus = await MessageBus().connect()
        self.bus.export(OBJ_PATH, self.root)
        self.bus.export(OBJ_PATH, self.player)
        delay = 1
        while True:
            try:
                async with websockets.connect(self.ws_url, max_size=None) as ws:
                    self.ws = ws
                    delay = 1
                    log.info("connected to %s", self.ws_url)
                    async for raw in ws:
                        try:
                            msg = json.loads(raw)
                        except ValueError:
                            continue
                        if msg.get("type") == "playback_state":
                            await self.apply(msg)
                        elif msg.get("type") == "command_result" and not msg.get("success", True):
                            log.warning("command failed: %s", raw)
            except (OSError, websockets.WebSocketException) as e:
                log.info("soloist unreachable (%s); retrying in %ss", e, delay)
            self.ws = None
            self.state.msg = {}
            await self.set_owned(False)
            await asyncio.sleep(delay)
            delay = min(delay * 2, 30)


class Root(ServiceInterface):
    def __init__(self, bridge):
        super().__init__("org.mpris.MediaPlayer2")
        self.b = bridge

    @method()
    def Raise(self):
        pass

    @method()
    def Quit(self):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def CanQuit(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def CanRaise(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def HasTrackList(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def Identity(self) -> "s":
        return "Spotify"

    @dbus_property(access=PropertyAccess.READ)
    def DesktopEntry(self) -> "s":
        # Icon themes (Papirus included) carry a "spotify" icon even without
        # the Spotify client installed.
        return "spotify"

    @dbus_property(access=PropertyAccess.READ)
    def SupportedUriSchemes(self) -> "as":
        return ["spotify"]

    @dbus_property(access=PropertyAccess.READ)
    def SupportedMimeTypes(self) -> "as":
        return []


class Player(ServiceInterface):
    def __init__(self, bridge):
        super().__init__("org.mpris.MediaPlayer2.Player")
        self.b = bridge

    def capability(self, name, s):
        a = s.actions()
        has = s.item is not None
        return {
            "CanGoNext": has and "skip_next" in a,
            "CanGoPrevious": has and "skip_prev" in a,
            # Resuming isn't listed among Soloist's actions; it can play
            # whenever something is loaded.
            "CanPlay": has,
            "CanPause": has and ("pause" in a or s.status == "Paused"),
            "CanSeek": has and "seek" in a,
        }[name]

    def _go(self, coro):
        asyncio.get_running_loop().create_task(coro)

    # --- methods ---------------------------------------------------------

    @method()
    def Next(self):
        self._go(self.b.send("skip_next"))

    @method()
    def Previous(self):
        self._go(self.b.send("skip_prev"))

    @method()
    def Pause(self):
        self._go(self.b.send("pause"))

    @method()
    def Play(self):
        self._go(self.b.send("play"))

    @method()
    def PlayPause(self):
        self._go(self.b.send("pause" if self.b.state.status == "Playing" else "play"))

    @method()
    def Stop(self):
        self._go(self.b.send("pause"))

    @method()
    def Seek(self, offset: "x"):
        pos = self.b.state.position_us() + offset
        if pos < 0:
            pos = 0
        length = self.b.state.length_ms() * 1000
        if length and pos > length:
            self._go(self.b.send("skip_next"))
        else:
            self._go(self.b.send("seek", position_ms=int(pos // 1000)))

    @method()
    def SetPosition(self, track_id: "o", position: "x"):
        length = self.b.state.length_ms() * 1000
        if track_id != self.b.state.track_id() or position < 0 or (length and position > length):
            return
        self._go(self.b.send("seek", position_ms=int(position // 1000)))

    @method()
    def OpenUri(self, uri: "s"):
        self._go(self.b.send("play", uri=uri))

    @signal()
    def Seeked(self, position) -> "x":
        return position

    # --- properties ------------------------------------------------------

    @dbus_property(access=PropertyAccess.READ)
    def PlaybackStatus(self) -> "s":
        return self.b.state.status

    @dbus_property()
    def LoopStatus(self) -> "s":
        return self.b.state.loop_status()

    @LoopStatus.setter
    def LoopStatus(self, value: "s"):
        async def go():
            await self.b.send("set_repeat_track", enabled=value == "Track")
            await self.b.send("set_repeat_context", enabled=value == "Playlist")

        self._go(go())

    @dbus_property(access=PropertyAccess.READ)
    def Rate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def MinimumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def MaximumRate(self) -> "d":
        return 1.0

    @dbus_property()
    def Shuffle(self) -> "b":
        return self.b.state.shuffle()

    @Shuffle.setter
    def Shuffle(self, value: "b"):
        self._go(self.b.send("set_shuffle", enabled=bool(value)))

    @dbus_property(access=PropertyAccess.READ)
    def Metadata(self) -> "a{sv}":
        return self.b.state.metadata()

    @dbus_property()
    def Volume(self) -> "d":
        return self.b.state.volume()

    @Volume.setter
    def Volume(self, value: "d"):
        self._go(self.b.send("set_volume", volume=round(max(0.0, min(1.0, value)) * 100)))

    @dbus_property(access=PropertyAccess.READ)
    def Position(self) -> "x":
        return self.b.state.position_us()

    @dbus_property(access=PropertyAccess.READ)
    def CanGoNext(self) -> "b":
        return self.capability("CanGoNext", self.b.state)

    @dbus_property(access=PropertyAccess.READ)
    def CanGoPrevious(self) -> "b":
        return self.capability("CanGoPrevious", self.b.state)

    @dbus_property(access=PropertyAccess.READ)
    def CanPlay(self) -> "b":
        return self.capability("CanPlay", self.b.state)

    @dbus_property(access=PropertyAccess.READ)
    def CanPause(self) -> "b":
        return self.capability("CanPause", self.b.state)

    @dbus_property(access=PropertyAccess.READ)
    def CanSeek(self) -> "b":
        return self.capability("CanSeek", self.b.state)

    @dbus_property(access=PropertyAccess.READ)
    def CanControl(self) -> "b":
        return True


def main():
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    asyncio.run(Bridge(sys.argv[1]).run())


if __name__ == "__main__":
    main()
