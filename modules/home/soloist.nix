# Spotify Soloist (headless Spotify Connect client) as a systemd *user* service,
# with canora as its interface.
#
# Not the nixpkgs services.soloist NixOS module: that one asserts system-wide
# PipeWire, which breaks Bluetooth/portals/rtkit/Asahi DSP on a desktop. As a
# user unit it is just another client of the session's per-user PipeWire.
# Trade-off: it only runs while you're logged in.
#
# canora (the canora flake input, a fork that plays through Soloist) browses
# and searches the library and drives Soloist over its WebSocket API. Its
# windowless `canora daemon` runs beside Soloist and is the MPRIS player: the
# bar's media chip, playerctl and media keys see it whether or not the window
# is open, and the chip's Raise opens the window. A window leaves MPRIS to the
# daemon, so there is only ever one player. Like the old soloist-mpris bridge
# it replaced, the player is published only while something is loaded.
{inputs, ...}: {
  flake.modules.homeManager.soloist = {
    config,
    lib,
    pkgs,
    ...
  }: let
    ws = "127.0.0.1:5770";
    canora = inputs.canora.packages.${pkgs.stdenv.hostPlatform.system}.canora.override {
      # A registered Web API client identifier; without one Spotify rate
      # limits the library reads. It is public (PKCE, no secret).
      spotifyClientId = "423ccb2244524405a197b366768eabf8";
    };
  in {
    home.packages = [
      pkgs.soloist # for `soloist ctl`
      canora
    ];

    xdg.desktopEntries.canora = {
      name = "canora";
      genericName = "Spotify library";
      comment = "Browse Spotify and play it through Soloist";
      exec = "canora";
      # Icon themes (Papirus included) carry a "spotify" icon.
      icon = "spotify";
      categories = ["Audio" "Music" "Player"];
    };

    systemd.user.services.soloist = {
      Unit = {
        Description = "Spotify Soloist headless Spotify Connect client";
        Documentation = ["https://developer.spotify.com/documentation/soloist"];
        After = ["pipewire.service" "pipewire-pulse.service" "wireplumber.service"];
        Wants = ["pipewire.service"];
      };
      Service = {
        # TEMPORARY: plaintext key outside the repo, for testing. soloist only
        # accepts the key via -k/--api-key (no file/env option), so it is
        # visible in `ps` regardless of where it is stored.
        # Data/cache dirs default to $STATE_DIRECTORY/$CACHE_DIRECTORY, i.e.
        # ~/.local/state/soloist and ~/.cache/soloist; canora finds the
        # socket from ws.addr/ws.port there.
        ExecStart = toString (pkgs.writeShellScript "soloist-start" ''
          exec ${lib.getExe pkgs.soloist} \
            --api-key "$(cat ${config.xdg.configHome}/soloist/api-key)" \
            --device-name hardin-nix \
            --ws ${ws}
        '');
        StateDirectory = "soloist";
        CacheDirectory = "soloist";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = ["default.target"];
    };

    # Starts and stops with soloist; reconnects by itself if soloist restarts.
    # A window opened by Raise runs as its own transient unit (systemd-run),
    # so restarting this does not close it.
    systemd.user.services.canora = {
      Unit = {
        Description = "canora: media controls (MPRIS) for Spotify Soloist";
        After = ["soloist.service"];
        PartOf = ["soloist.service"];
      };
      Service = {
        ExecStart = "${lib.getExe canora} daemon";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = ["soloist.service"];
    };
  };
}
