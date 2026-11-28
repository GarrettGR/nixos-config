{...}: {
  flake.modules.homeManager.tmux = {pkgs, ...}: {
    programs.tmux = {
      enable = true;
      shortcut = "a";
      terminal = "tmux-256color"; # screen-256color lacks italics/strikethrough
      historyLimit = 10000;
      mouse = true;
      keyMode = "vi";
      escapeTime = 10; # default 500ms makes Esc in nvim lag
      focusEvents = true; # lets nvim autoread on pane focus

      extraConfig = ''
        set -g status-style bg=black,fg=white
        set -g window-status-current-style bg=white,fg=black,bold

        set -g renumber-windows on
        set -g base-index 1
        setw -g pane-base-index 1

        bind | split-window -h -c "#{pane_current_path}"
        bind - split-window -v -c "#{pane_current_path}"

        bind r source-file ~/.config/tmux/tmux.conf \; display "Reloaded!"

        bind h select-pane -L
        bind j select-pane -D
        bind k select-pane -U
        bind l select-pane -R

        set -as terminal-features ",xterm-ghostty:RGB"
        set -as terminal-features ",*256col*:RGB"
      '';

      # HM emits each plugin's extraConfig right before its run-shell, and all
      # plugins before the top-level extraConfig. status-right must therefore
      # live here: cpu substitutes its #{cpu_*} placeholders at load time, and
      # continuum appends its autosave hook to status-right at load time, so a
      # status-right set afterwards would silently disable both.
      plugins = with pkgs.tmuxPlugins; [
        {
          plugin = cpu;
          extraConfig = ''
            set -g status-right '#{cpu_bg_color} CPU: #{cpu_icon} #{cpu_percentage} | %a %h-%d %H:%M '
          '';
        }
        resurrect
        yank
        {
          plugin = continuum;
          extraConfig = ''
            set -g @continuum-restore 'on'
          '';
        }
      ];
    };
  };
}
