# System theming. Self-imports the upstream stylix module.
{inputs, ...}: {
  flake.modules.nixos.stylix = {pkgs, ...}: {
    imports = [inputs.stylix.nixosModules.stylix];

    stylix = {
      enable = true;

      # should probably re-enable once release matches...
      enableReleaseChecks = false;

      base16Scheme = "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";

      polarity = "dark";

      cursor = {
        package = inputs.rose-pine-hyprcursor.packages.${pkgs.stdenv.hostPlatform.system}.default;
        name = "BreezX-RosePine-Linux";
        size = 24;
      };

      # Stylix's ghostty target sets background-opacity from this option
      # (default 1.0), which otherwise wins over modules/home/ghostty.nix's
      # setting since ghostty config keys are last-write-wins.
      opacity = {
        terminal = 0.85;
        # desktop/popups feed Stylix's bar and notification targets; Atoll
        # draws both here and has its own opacity options (home/atoll.nix).
        desktop = 0.85;
        popups = 0.85;
        applications = 0.85; # zen-browser chrome/content
      };

      # Icon theme for GTK/Qt apps and the Quickshell bar (which reads the
      # theme name from here). Papirus covers tray/app icons far better than
      # bare hicolor.
      icons = {
        enable = true;
        package = pkgs.papirus-icon-theme;
        dark = "Papirus-Dark";
        light = "Papirus-Light";
      };

      fonts.monospace = {
        package = pkgs.nerd-fonts.jetbrains-mono;
        name = "JetBrainsMono Nerd Font Mono";
      };
    };
  };
}
