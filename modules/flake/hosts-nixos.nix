{
  inputs,
  config,
  ...
}: let
  m = config.flake.modules;
  userName = config.flake.user.name;

  mkNixos = {
    system,
    nixosModules ? [],
    homeModules ? [],
    homeCore ? m.homeManager.core,
    hostModule,
  }:
    inputs.nixpkgs.lib.nixosSystem {
      specialArgs = {
        inherit inputs;
        flakeUser = config.flake.user;
      };
      modules =
        [
          m.nixos.base
          m.nixos.users
          m.nixos.stylix
          m.nixos.nvf
          inputs.home-manager.nixosModules.home-manager
          {
            nixpkgs.hostPlatform = system;
            nixpkgs.config.allowUnfree = true;
            # CLion is flagged insecure (CVE-2026-111497/114938, nixpkgs#590447);
            # allowed by name so version bumps don't re-break evaluation. The
            # plugin wrapper (dev-gui) inherits its meta, so it's listed too.
            nixpkgs.config.allowInsecurePredicate = pkg:
              builtins.elem (inputs.nixpkgs.lib.getName pkg) ["clion" "clion-with-plugins"];

            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              extraSpecialArgs = {inherit inputs;};
              users.${userName} = {
                imports = [homeCore] ++ homeModules;
                home.username = userName;
                home.homeDirectory = "/home/${userName}";
                home.stateVersion = "25.05";
              };
            };
          }
          hostModule
        ]
        ++ nixosModules;
    };
in {
  flake.nixosConfigurations = {
    hardin-nix = mkNixos {
      system = "aarch64-linux";
      nixosModules = [
        m.nixos.asahi
        m.nixos.disko-asahi
        m.nixos.btrfs
        m.nixos.keyboard
        m.nixos.titdb
        m.nixos.display-manager
        m.nixos.ios-usb
        m.nixos.logitech
        m.nixos.desktop
        m.nixos.networking
        m.nixos.packages
        m.nixos.asahi_debug
        m.nixos.steam-asahi
        m.nixos.atoll
        m.nixos.prometheus-agent
        # m.nixos.filesystems
        inputs.determinate.nixosModules.default
        m.nixos.smartctl-exporter
      ];
      homeModules = [
        m.homeManager.linux
        m.homeManager.desktop
        m.homeManager.atoll
        m.homeManager.zen
        m.homeManager.soloist
      ];
      hostModule = ../../hosts/hardin-nix;
    };

    arrakis-nix = mkNixos {
      system = "x86_64-linux";
      nixosModules = [
        m.nixos.disko-btrfs
        m.nixos.btrfs
        m.nixos.disk-health
        m.nixos.nix-caches-cuda
        m.nixos.keyboard
        m.nixos.display-manager
        m.nixos.n8n
        m.nixos.desktop
        m.nixos.gaming
        m.nixos.networking
        m.nixos.ios-usb
        m.nixos.nfs
        m.nixos.logitech
        m.nixos.packages
        m.nixos.resolve
        m.nixos.atoll
        m.nixos.ddc
        m.nixos.node-exporter
        m.nixos.nvidia-gpu-exporter
        m.nixos.smartctl-exporter
        m.nixos.process-exporter
        m.nixos.pdu-exporter
      ];
      homeModules = [
        m.homeManager.linux
        m.homeManager.desktop
        m.homeManager.atoll
        m.homeManager.zen
        m.homeManager.resolve
      ];
      hostModule = ../../hosts/arrakis-nix;
    };

    hyperion-nix = mkNixos {
      system = "x86_64-linux";
      nixosModules = [
        m.nixos.nix-caches-cuda
        m.nixos.keyboard
        m.nixos.nixflix
        m.nixos.thelounge
        m.nixos.audiobookshelf
        # cloudflare-tunnel: the university network blocks port 7844, so
        # tycho-nix fronts hyperion's public subdomains instead.
        m.nixos.networking
        m.nixos.monitoring
        m.nixos.nvidia-gpu-exporter
        # m.nixos.filesystems
        m.nixos.smartctl-exporter
        m.nixos.process-exporter
      ];
      homeModules = [
        m.homeManager.linux
        m.homeManager.zen
      ];
      hostModule = ../../hosts/hyperion-nix;
    };

    tycho-nix = mkNixos {
      system = "x86_64-linux";
      nixosModules = [m.nixos.node-exporter];
      homeCore = m.homeManager.cli;
      hostModule = ../../hosts/tycho-nix;
    };

    rocinante-wsl-nix = mkNixos {
      system = "x86_64-linux";
      nixosModules = [
        inputs.nixos-wsl.nixosModules.default
      ];
      homeModules = [
        m.homeManager.linux
        m.homeManager.zen
      ];
      hostModule = ../../hosts/rocinante-wsl-nix;
    };
  };
}
