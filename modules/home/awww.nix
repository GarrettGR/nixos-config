# Wallpaper daemon (awww) + a systemd-user timer that rotates wallpapers.
# Linux/Wayland-only (systemd user services); consumed by the desktop feature,
# never on darwin.
{...}: {
  flake.modules.homeManager.awww = {
    config,
    pkgs,
    lib,
    ...
  }: let
    awww = config.services.awww.package;

    transition = {
      type = "random";
      fps = 120;
      durationSec = 1;
      bezier = ".54,0,.34,.99";
    };
    resize = "crop";
    filter = "Lanczos3";

    rotateInterval = "1h";

    wallpapers = [
      (pkgs.fetchurl {
        url = "https://images.pexels.com/photos/1141853/pexels-photo-1141853.jpeg";
        hash = "sha256-YTyZXHSqBuKRghrm9/0QWjaO50z2xIea3ZsXzdlAx0c=";
      })
      (pkgs.fetchurl {
        url = "https://images.pexels.com/photos/3131634/pexels-photo-3131634.jpeg";
        hash = "sha256-jyI9gFBi6+Lp6aFGp8Qx8bjHLBhoUyg4iKI7ULYCzrY=";
      })
      (pkgs.fetchurl {
        url = "https://images.pexels.com/photos/18997075/pexels-photo-18997075.jpeg";
        hash = "sha256-fOmAjYzf1o4/jKDhcJRj2nTQo/8NZlGR6X9xunAZm/w=";
      })
      (pkgs.fetchurl {
        url = "https://images.pexels.com/photos/3013995/pexels-photo-3013995.jpeg";
        hash = "sha256-gZnaD7VbYolsDmyRuYXLmH5LYbod/WJ5C1HsNEJF7MA=";
      })
    ];

    currentLink = "${config.xdg.cacheHome}/awww-current";

    imgArgs = lib.escapeShellArgs [
      "--transition-type"
      transition.type
      "--transition-fps"
      (toString transition.fps)
      "--transition-duration"
      (toString transition.durationSec)
      "--transition-bezier"
      transition.bezier
      "--resize"
      resize
      "--filter"
      filter
    ];

    setWallpaper = pkgs.writeShellScript "awww-set-wallpaper" ''
      for _ in $(seq 1 40); do
        ${awww}/bin/awww query >/dev/null 2>&1 && break
        sleep 0.1
      done
      pick=$(${pkgs.coreutils}/bin/shuf -n 1 -e ${lib.escapeShellArgs (map toString wallpapers)})
      ${pkgs.coreutils}/bin/mkdir -p "${config.xdg.cacheHome}"
      ${pkgs.coreutils}/bin/ln -sfn "$pick" "${currentLink}"
      exec ${awww}/bin/awww img "$pick" ${imgArgs}
    '';

    fillOutputs = pkgs.writeShellApplication {
      name = "awww-fill";
      runtimeInputs = [awww pkgs.coreutils pkgs.gnused pkgs.gnugrep];
      text = ''
        img=$(readlink -e "${currentLink}") || exit 0
        for _ in $(seq 1 30); do
          blank=$(awww query 2>/dev/null | sed -n 's/^[^:]*: \([^:]*\): .*currently displaying: color: .*/\1/p' | paste -sd, -)
          if [ -n "$blank" ]; then
            exec awww img --outputs "$blank" "$img" ${imgArgs}
          fi
          sleep 0.1
        done
      '';
    };
  in {
    services.awww = {
      enable = true;
      extraArgs = ["--no-cache"];
    };

    home.packages = [fillOutputs];

    systemd.user.services.awww-wallpaper = {
      Unit = {
        Description = "Apply a random wallpaper via awww";
        Requires = ["awww.service"];
        After = ["awww.service"];
        PartOf = ["awww.service"];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${setWallpaper}";
      };
      Install.WantedBy = ["awww.service"];
    };

    systemd.user.timers.awww-wallpaper = {
      Unit = {
        Description = "Rotate awww wallpaper every ${rotateInterval}";
        PartOf = ["awww.service"];
      };
      Timer = {
        OnUnitActiveSec = rotateInterval;
        Unit = "awww-wallpaper.service";
      };
      Install.WantedBy = ["awww.service"];
    };
  };
}
