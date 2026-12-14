# hardin-nix host-local home config. The shared home (core, linux, desktop,
# atoll, zen) is attached by the builder; only the display layout is
# host-specific here.
{...}: {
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
  
  # Asahi's display driver has no gamma LUTs (wl-gammarelay-rs gets
  # gamma_control "failed"), so external monitors have no brightness method
  # yet; its CRTCs do support CTM, which the stage-2 brightness daemon will use.
  brightness.gamma.enable = false;

  # M2 Max: cpu0-3 are the efficiency (Blizzard) cores, cpu4-11 performance
  # (Avalanche); same split as the Apple Silicon Grafana dashboard.
  programs.atoll.metrics.cpuClusters = {
    Efficiency = "[0-3]";
    Performance = "[4-9]|1[01]";
  };
}
