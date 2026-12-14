# hardin-nix host-local config. Shared features (base, users, stylix, nvf, asahi,
# desktop, networking, titdb, …) are attached by modules/flake/hosts-nixos.nix.
{
  config,
  flakeUser,
  lib,
  pkgs,
  ...
}: {
  imports = [
    ./hardware.nix
    ./packages.nix
  ];

  networking.hostName = "hardin-nix";

  # determinate provides nix; keep it instead of the lix default from nix-settings.
  nix.package = lib.mkDefault pkgs.nix;

  # this probably needs to be reviewed at some point... this shouldn't get pushed every second
  programs.atoll.procExporter.enable = !config.services.prometheus.enableAgentMode;

  services.prometheus.exporters.smartctl = {
    # The main namespace only; nvme0n2/n3 are Apple's small system namespaces.
    devices = ["/dev/disk/by-id/nvme-APPLE_SSD_AP1024Z_0ba01ecb83148402"];
    # smartctl_exporter always asks for the NVMe error log (--log=error);
    # Apple's controller rejects that log page ("Invalid Log Page"), and the
    # exporter discards any read carrying an error message, so nothing was
    # exported. A smartctl that drops just that argument.
    extraFlags = [
      "--smartctl.path=${pkgs.writeShellScript "smartctl-no-error-log" ''
        args=()
        for a in "$@"; do [ "$a" = --log=error ] || args+=("$a"); done
        exec ${lib.getExe' pkgs.smartmontools "smartctl"} "''${args[@]}"
      ''}"
    ];
  };

  home-manager.users.${flakeUser.name}.imports = [./home-manager];
}
