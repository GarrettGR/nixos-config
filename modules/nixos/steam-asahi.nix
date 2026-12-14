# Steam on Apple Silicon, without distrobox: Valve's native ARM64 Steam client
# (public beta) running inside a muvm microVM. The microVM is required even for
# ARM64 binaries, because Valve's builds assume 4K pages and Asahi runs 16K.
#
# Windows games run through "Proton (ARM64)", which brings its own FEX for x86
# code. x86 *Linux* games go through Steam's own "FEX-Emu" compat tool, which
# expects an x86_64 rootfs with Mesa at /usr/share/guestos/fex-mesa; none is
# provided, so they exit immediately. Force a Proton ARM64 tool for those games.
#
# Do NOT combine with modules/gaming.nix: nixpkgs' programs.steam is x86-only
# (it needs the i686 package set) and fails to evaluate on aarch64.
#
# The client is downloaded at first launch into ~/.local/share/Steam, outside
# flake.lock; Steam then updates itself like on any other distro.
{
  inputs,
  config,
  ...
}: let
  # Captured here: inside the NixOS module below, `config` is the system's.
  userName = config.flake.user.name;
in {
  flake.modules.nixos.steam-asahi = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.programs.steam-asahi;

    # --- Tray icon bridge -------------------------------------------------
    # muvm gives the guest no D-Bus session bus, so Steam (SDL3's tray, which
    # speaks StatusNotifierItem) has nothing to register with. The bridge:
    #
    #   Steam (guest) -> $XDG_RUNTIME_DIR/bus (guest socat)
    #     -> TCP to the guest's default gateway, which passt maps to host
    #        127.0.0.1 -> host socat -> xdg-dbus-proxy -> host session bus
    #
    # xdg-dbus-proxy filters the bus down to the tray protocol, so Steam can't
    # reach notifications, portals or anything else on the session. Its
    # wildcards match whole dotted components only, so SDL3's
    # "org.kde.StatusNotifierItem-<pid>-<n>" needs `org.kde.*`; the guest PID
    # varies, so it can't be pinned the way Flatpak pins "-2-1".
    #
    # The relay port is bound to 127.0.0.1 and only reaches the filtered proxy,
    # so a local process connecting to it can do no more than Steam can.
    trayPort = 47357;
    trayDir = "steam-asahi-tray"; # under $XDG_RUNTIME_DIR

    # Guest side, run by muvm as the user before the guest server starts
    # (`-X` takes an executable path and waits for it, so socat is detached).
    guestTrayRelay = pkgs.writeShellApplication {
      name = "steam-asahi-guest-tray-relay";
      runtimeInputs = with pkgs; [socat gawk coreutils util-linux];
      text = ''
        # passt mirrors the host's gateway, so look it up instead of hardcoding.
        gw_hex=$(awk '$2 == "00000000" { print $3; exit }' /proc/net/route)
        if [[ -z "$gw_hex" ]]; then
          echo "steam-asahi tray: no default route in guest; tray disabled" >&2
          exit 0
        fi
        gw=$(printf '%d.%d.%d.%d' "0x''${gw_hex:6:2}" "0x''${gw_hex:4:2}" "0x''${gw_hex:2:2}" "0x''${gw_hex:0:2}")

        sock="$XDG_RUNTIME_DIR/bus"
        rm -f "$sock"
        setsid -f socat "UNIX-LISTEN:$sock,fork,mode=0600" "TCP:$gw:${toString trayPort}" \
          </dev/null >/dev/null 2>&1

        # Don't let Steam start before the bus socket exists.
        for _ in $(seq 50); do
          [[ -S "$sock" ]] && exit 0
          sleep 0.1
        done
        echo "steam-asahi tray: guest bus socket never appeared" >&2
      '';
    };

    # Steam's tray is GTK2 libappindicator, dlopen'd as libappindicator.so.1;
    # without it Steam silently skips the tray. Valve ships it only in the x86
    # runtimes, and nixpkgs dropped the GTK2 stack in 2026-08 (the GTK3 build
    # can't be loaded into Steam's GTK2 process). Rebuilt here from the
    # nixos-25.05 expressions against the current package set, so it links the
    # same gtk2/glib as Steam's FHS env instead of a second, older stack.
    # Goes when gtk2 itself leaves nixpkgs (before 27.05) and takes this
    # whole module with it.
    oldExprs = "${inputs.nixpkgs-stable}/pkgs/by-name/li";
    libdbusmenu-gtk2 = pkgs.callPackage "${oldExprs}/libdbusmenu/package.nix" {gtkVersion = "2";};
    libindicator-gtk2 = pkgs.callPackage "${oldExprs}/libindicator/package.nix" {gtkVersion = "2";};
    libappindicator-gtk2 = pkgs.callPackage "${oldExprs}/libappindicator/package.nix" {
      gtkVersion = "2";
      inherit libdbusmenu-gtk2 libindicator-gtk2;
      # GTK3 / Mono variants: unused, and gone from current nixpkgs.
      libindicator-gtk3 = null;
      libdbusmenu-gtk3 = null;
      mono = null;
      gtk-sharp-2_0 = null;
      gtk-sharp-3_0 = null;
    };

    # muvm as the steam-asahi launcher sees it: bring up the host relay, then
    # add the guest relay and point Steam at the guest bus. A failure here
    # only costs the tray icon, never the launch.
    muvmWithTray = pkgs.writeShellApplication {
      name = "muvm";
      runtimeInputs = [pkgs.systemd pkgs.coreutils];
      text = ''
        systemctl --user start steam-asahi-tray-relay.service \
          || echo "steam-asahi: tray relay failed to start; no tray icon" >&2
        exec ${lib.getExe pkgs.muvm} \
          --user-execute-pre=${lib.getExe guestTrayRelay} \
          --env="DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus" \
          "$@"
      '';
    };
  in {
    imports = [inputs.steam-asahi.nixosModules.default];

    programs.steam-asahi = {
      enable = true;
      # Adds the user to `kvm` (muvm needs /dev/kvm).
      users = [userName];
      # DRM native context: the guest drives the host's Asahi GPU via virtio-gpu.
      gpuMode = "drm";
      # Into both the guest FHS env and nix-ld, where Steam's dlopen finds it.
      extraLibraries = [libappindicator-gtk2];
      # Upstream's own package, built against the tray-bridging muvm wrapper.
      package = pkgs.callPackage "${inputs.steam-asahi}/pkgs/steam-asahi" {
        inherit (cfg) gpuMode extraLibraries;
        muvm = muvmWithTray;
      };
    };

    systemd.user.services = {
      steam-asahi-tray-proxy = {
        description = "Tray-only D-Bus proxy for Steam in muvm";
        serviceConfig = {
          RuntimeDirectory = trayDir;
          ExecStart = lib.escapeShellArgs [
            (lib.getExe pkgs.xdg-dbus-proxy)
            "unix:path=%t/bus"
            "%t/${trayDir}/bus"
            "--filter"
            "--own=org.kde.*"
            "--talk=org.kde.StatusNotifierWatcher"
          ];
          Restart = "on-failure";
        };
      };

      steam-asahi-tray-relay = {
        description = "Localhost TCP relay from the Steam muvm guest to the tray proxy";
        requires = ["steam-asahi-tray-proxy.service"];
        after = ["steam-asahi-tray-proxy.service"];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            (lib.getExe pkgs.socat)
            "TCP-LISTEN:${toString trayPort},bind=127.0.0.1,reuseaddr,fork"
            "UNIX-CONNECT:%t/${trayDir}/bus"
          ];
          Restart = "on-failure";
        };
      };
    };

    # steam-asahi's runtimeLibraries include gtk2 (Steam's client still links
    # it), which nixpkgs marks "broken" as a removal notice ahead of NixOS 27.05
    # rather than because it fails to build. Allowed by name only, so other
    # broken packages still stop evaluation.
    nixpkgs.config.problems.handlers."gtk+".broken = "ignore";
  };
}
