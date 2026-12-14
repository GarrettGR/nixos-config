# hyperion-nix host-local config (headless media server). Shared features (base,
# users, stylix, nvf, nixflix, cloudflare-tunnel, gaming, networking, …) are
# attached by the builder. Runs Plasma (host-local), not the shared hypr desktop.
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
    };
    remoteWriteReceiver = true; # hardin-nix pushes via prometheus-agent
    retentionSize = "50GB"; # ~280GB free on /; 30d retention likely binds first
    appleSiliconDashboard = true; # host picker + filter to only show hardin / future asahi machines
    grafana.domain = "grafana.garrettgr.net";
  };

  services.containers = {
    enableDocker = true;
    enableSingularity = false;
  };
}
