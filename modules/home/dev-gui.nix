# Graphical dev tools (IDEs). Workstation-only: imported by core, never by the
# headless remote profiles. Terminal tooling lives in dev.
{inputs, ...}: {
  flake.modules.homeManager.dev-gui = {
    lib,
    pkgs,
    ...
  }: let
    # Marketplace plugins baked into the IDE; versions are resolved against
    # the CLion release by nix-jetbrains-plugins. CLion settings themselves
    # (font, colour scheme) live in a versioned ~/.config/JetBrains dir the
    # IDE rewrites, so they're chosen once in the IDE rather than managed.
    clionPlugins = inputs.nix-jetbrains-plugins.lib.pluginsForIde pkgs pkgs.clion [
      "IdeaVIM"
      "com.github.catppuccin.jetbrains" # Catppuccin theme, to match Stylix
      "com.github.catppuccin.jetbrains_icons"
      "com.anthropic.code.plugin" # Claude Code: diffs/selection/diagnostics for the CLI
    ];
  in {
    home.packages = with pkgs; [
      (jetbrains.plugins.addPlugins clion (lib.attrValues clionPlugins))
      rust-rover
      # rider
    ];

    # IdeaVim, kept close to the plain vim config (modules/home/vim.nix).
    home.file.".ideavimrc".text = ''
      set number
      set relativenumber
      set ignorecase
      set smartcase
      set incsearch
      set hlsearch
      " Let J join lines the IDE's way (e.g. merging string literals).
      set ideajoin
    '';
  };
}
