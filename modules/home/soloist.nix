# Spotify Soloist (headless Spotify Connect client) as a systemd *user* service.
#
# Not the nixpkgs services.soloist NixOS module: that one asserts system-wide
# PipeWire, which breaks Bluetooth/portals/rtkit/Asahi DSP on a desktop. As a
# user unit it is just another client of the session's per-user PipeWire.
# Trade-off: it only runs while you're logged in.
{...}: {
  flake.modules.homeManager.soloist = {
    config,
    lib,
    pkgs,
    ...
  }: {
    home.packages = [pkgs.soloist]; # for `soloist ctl`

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
        # ~/.local/state/soloist and ~/.cache/soloist.
        ExecStart = toString (pkgs.writeShellScript "soloist-start" ''
          exec ${lib.getExe pkgs.soloist} \
            --api-key "$(cat ${config.xdg.configHome}/soloist/api-key)" \
            --device-name hardin-nix \
            --ws 127.0.0.1:5770
        '');
        StateDirectory = "soloist";
        CacheDirectory = "soloist";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = ["default.target"];
    };
  };
}
