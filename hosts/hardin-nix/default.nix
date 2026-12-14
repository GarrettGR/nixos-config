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

  home-manager.users.${flakeUser.name}.imports = [./home-manager];
}
