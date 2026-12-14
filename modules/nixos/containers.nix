{config, ...}: let
  top = config;
in {
  flake.modules.nixos.containers = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.services.containers;
  in {
    imports = [
      ./containers/_docker.nix
      ./containers/_singularity.nix
    ];

    options.services.containers = {
      enableDocker = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Docker container runtime";
      };

      enableSingularity = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Singularity container runtime";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = top.flake.user.name;
        description = "User to add to container groups";
      };

      enableNvidia = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Expose NVIDIA GPUs to containers through the NVIDIA Container Toolkit
          (CDI specs generated at boot). Use `--device nvidia.com/gpu=all`.
        '';
      };

      enableBuildTools = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable container build tools (buildah, podman, etc.)";
      };
    };

    config = {
      warnings =
        []
        ++ lib.optional (!config.users.users ? ${cfg.user}) "Container user '${cfg.user}' does not exist. Container group membership will be skipped.";

      environment.systemPackages = lib.mkIf cfg.enableBuildTools (with pkgs; [
        podman
      ]);

      hardware.nvidia-container-toolkit.enable = cfg.enableNvidia;
    };
  };
}
