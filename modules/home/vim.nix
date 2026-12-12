# Plain vim, kept close to stock. Lives in cli so every home (workstations,
# the Mac, Wulver) gets the same vimrc.
{...}: {
  flake.modules.homeManager.vim = {pkgs, ...}: {
    programs.vim = {
      enable = true;
      # Home Manager defaults to vim-full (GTK GUI, ~600 MiB closure); the
      # terminal-only build is enough and keeps Wulver's ~/.nix small.
      packageConfigurable = pkgs.vim;
      settings = {
        # Hybrid numbering: the cursor line shows its absolute number, every
        # other line its distance from the cursor (for counts like 5j / d3k).
        number = true;
        relativenumber = true;
      };
    };
  };
}
