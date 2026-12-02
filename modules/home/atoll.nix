# Atoll, the Quickshell desktop shell (its own flake input): notch-aware
# Material 3 bar, control center, notifications (replaces dunst), media and
# OSD. Replaces waybar on hosts that opt in. Registers both halves under one
# name; per-host values (notches, CPU clusters) live in the host's home
# config.
{inputs, ...}: let
  atoll = inputs.atoll;
in {
  # UPower, the shell's fonts, and the per-process CPU exporter wherever
  # Prometheus runs (on hardin: the debug specialisation).
  flake.modules.nixos.atoll = {
    imports = [atoll.nixosModules.default];
    programs.atoll.enable = true;
  };

  flake.modules.homeManager.atoll = {
    imports = [atoll.homeModules.default];
    programs.atoll = {
      enable = true;
      # nm-applet must keep running (it's the NetworkManager secret agent
      # that opens the NJIT SAML/Duo dialogs), but Wi-Fi and VPN live in
      # the control center, so its tray icon is redundant.
      trayHidden = ["nm-applet"];
      # Named workspaces from _hypr/workspaces.nix.
      workspaceIcons = {
        browser = "public";
        discord = "forum";
        terminal = "terminal";
        notes = "edit_note";
        chat = "forum";
      };
      # The session runs under uwsm.
      session.logout = ["uwsm" "stop"];
    };
  };
}
