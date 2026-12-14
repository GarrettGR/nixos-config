# Imported by ../containers.nix; underscore-prefixed so import-tree skips it as a
# standalone flake-parts module. Shares the services.containers option scope.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.containers;
in {
  config = lib.mkIf cfg.enableDocker {
    virtualisation.docker = {
      enable = true;
      enableOnBoot = true;
    };

    users.users.${cfg.user}.extraGroups = ["docker"];

    environment.systemPackages = with pkgs; [
      docker-compose
      docker-buildx
    ];

    virtualisation.docker.daemon.settings = {
      log-driver = "json-file";
      log-opts = {
        max-size = "10m";
        max-file = "3";
      };
    };
  };
}
