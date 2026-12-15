# hyperion-nix host-local config (headless media server). Shared features (base,
# users, stylix, nvf, nixflix, networking, monitoring, …) are attached by the
# builder. Headless by default; Plasma can be started by hand (see packages.nix).
{
  pkgs,
  ...
}: {
  imports = [
    ./hardware.nix
    ./packages.nix
  ];

  boot = {
    loader.systemd-boot.enable = true;
    loader.efi.canTouchEfiVariables = true;

    kernelPackages = pkgs.linuxPackages_latest;

    # Blank the text console after 60s idle so the attached screen goes dark.
    kernelParams = ["consoleblank=60"];
  };

  networking.hostName = "hyperion-nix";

  home-manager.sharedModules = [{stylix.targets.qt.enable = false;}];

  systemd.targets.sleep.enable = false;
  systemd.targets.suspend.enable = false;
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;
  services.logind.settings.Login = {
    IdleAction = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
  };

  monitoring = {
    scrapeInterval = "15s";
    targets = {
      node = ["arrakis-nix" "hyperion-nix" "tycho-nix"];
      nvidia-gpu = ["arrakis-nix" "hyperion-nix"];
      smartctl = ["arrakis-nix" "hyperion-nix"];
      process = ["arrakis-nix" "hyperion-nix"];
      baytech = ["arrakis-nix"]; # wall power, Baytech RPC3-NC (pdu-exporter)
    };
    remoteWriteReceiver = true; # hardin-nix pushes via prometheus-agent
    retentionSize = "50GB"; # ~280GB free on /; 30d retention likely binds first
    appleSiliconDashboard = true; # host picker + filter to only show hardin / future asahi machines
    grafana.domain = "grafana.garrettgr.net";
  };

  services.prometheus.exporters.smartctl.devices = [
    "/dev/disk/by-id/nvme-SKHynix_HFS001TDE9X081N_KNB5N649810605Q5Y"
  ];

  services.containers = {
    enableDocker = true;
    enableSingularity = false;
  };
}
