{config, ...}: {
  flake.modules.homeManager.cli = {...}: {
    imports = [
      config.flake.modules.homeManager.shell
      config.flake.modules.homeManager.tmux
      config.flake.modules.homeManager.git
      config.flake.modules.homeManager.nix-index
      config.flake.modules.homeManager.vim
    ];

    programs.home-manager.enable = true;
  };
}
