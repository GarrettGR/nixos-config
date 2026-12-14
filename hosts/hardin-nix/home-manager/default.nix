# hardin-nix host-local home config. The shared home (core, linux, desktop,
# atoll, zen) is attached by the builder; only the display layout is
# host-specific here.
{
  lib,
  osConfig,
  ...
}: {
  imports = [
    ./monitors.nix
    ./kanshi.nix
    ./chromium.nix
  ];

  # Booted with appledrm.show_notch=1 (hardware.nix), so the panel's top
  # strip beside the notch is usable. The notch cutout itself is 185×32
  # logical px (scale 2), measured. The DT's apple,notch-height (74 px =
  # 37 logical) describes a taller band than the cutout, so it isn't used.
  programs.atoll.notches."eDP-1" = {
    width = 185;
    height = 32;
  };
  
  programs.atoll.metrics = lib.mkMerge [
    {
      # M2 Max: cpu0-3 are the efficiency (Blizzard) cores, cpu4-11
      # performance (Avalanche); same split as the Apple Silicon Grafana
      # dashboard.
      cpuClusters = {
        Efficiency = "[0-3]";
        Performance = "[4-9]|1[01]";
      };
    }

    # Default boot entry: Prometheus runs as an agent, which keeps no data and
    # has no query API, so read this host's data back from hyperion (offline:
    # unreachable; boot the debug entry for a local Prometheus). The debug
    # entry keeps Atoll's defaults: its local server, 1 s scrapes.
    (lib.mkIf osConfig.services.prometheus.enableAgentMode {
      prometheusUrl = osConfig.monitoring.collectorUrl;
      # hyperion holds every host: filter to this one.
      instance = osConfig.networking.hostName;
      # The agent scrapes every 15 s; rate() needs two samples in the window.
      rateWindow = "1m";
      grafanaUrl = "https://grafana.garrettgr.net";
    })
  ];
}
