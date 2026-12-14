# hyperion-nix host-local server bits. Headless by default: no display manager,
# so it boots to a text console. Plasma is installed but only starts on demand:
# log in on a local TTY and run `start-desktop`. X11 apps can also be forwarded
# over SSH.
{
  pkgs,
  lib,
  ...
}: {
  environment.systemPackages = with pkgs; [
    xauth
    (writeShellScriptBin "start-desktop" ''
      exec ${pkgs.dbus}/bin/dbus-run-session ${pkgs.kdePackages.plasma-workspace}/bin/startplasma-wayland "$@"
    '')
  ];

  services.openssh = lib.mkForce {
    enable = true;
    settings.X11Forwarding = true;
  };

  # Installed, not started: no sddm/autologin, so nothing launches it at boot.
  services.desktopManager.plasma6.enable = true;
}
