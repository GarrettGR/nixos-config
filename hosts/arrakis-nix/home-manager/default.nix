{pkgs, ...}: {
  imports = [
    ./hyprland.nix
    ./monitors.nix
    ./jetbrains.nix
  ];

  # Notifications and the OSD go to the Samsung (matched by model, so it
  # doesn't matter which port it's on). Without it connected, Atoll falls
  # back to the first output.
  programs.atoll.primaryOutputs = ["SAMSUNG"];

  # Launcher button at the left of the bar.
  programs.atoll.launcher = ["${pkgs.wofi}/bin/wofi" "--show" "drun"];
}
