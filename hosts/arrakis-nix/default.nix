# arrakis-nix host-local config. Shared features (base, users, stylix, nvf,
# desktop, gaming, networking, nfs, n8n, …) are attached by the builder.
{
  flakeUser,
  pkgs,
  ...
}: {
  imports = [
    ./hardware.nix
    ./swap.nix
    ./cuda.nix
    ./packages.nix
    ./users.nix
  ];

  boot = {
    loader.systemd-boot.enable = true;
    loader.efi.canTouchEfiVariables = true;

    kernelPackages = pkgs.linuxPackages_latest;
  };

  environment.systemPackages = with pkgs; [
    lact
  ];

  networking.hostName = "arrakis-nix";

  # The Baytech RPC3-NC metering arrakis's own PSU (pdu-exporter).
  monitoring.pdu.interface = "enp69s0";

  services.containers = {
    enableDocker = true;
    enableSingularity = true;
    enableNvidia = true;
  };

  home-manager.users.${flakeUser.name}.imports = [./home-manager];
}
