# hyperion-nix host-local server bits. Headless: no display manager or desktop
# session; X11 apps can still be forwarded over SSH.
{
  pkgs,
  lib,
  ...
}: {
  environment.systemPackages = with pkgs; [
    xauth
  ];

  services.openssh = lib.mkForce {
    enable = true;
    settings.X11Forwarding = true;
  };
}
