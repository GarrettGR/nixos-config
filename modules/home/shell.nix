{...}: {
  flake.modules.homeManager.shell = {
    config,
    pkgs,
    ...
  }: {
    programs.zsh = {
      enable = true;
      syntaxHighlighting.enable = true;

      dotDir = "${config.xdg.configHome}/zsh";

      history = {
        size = 10000;
        path = "${config.xdg.dataHome}/zsh/history";
        ignoreDups = true;
        expireDuplicatesFirst = true;
      };

      shellAliases = {
        c = "clear";
        l = "command ls -l";
        ls = "eza";
        ll = "eza --all --header --long";
        la = "eza --all";
        lt = "eza --tree --level=3";
        lr = "eza --recurse --level=2";
        lblk = "command lsblk";
        lsblk = "lsblk -o NAME,MODEL,SIZE,FSTYPE,MOUNTPOINTS,LABEL,UUID";
        cat = "bat";
        ccat = "command cat";
        rl = "exec zsh";
        gs = "git status";
        gc = "git commit";
        gd = "git diff";
      };

      # Plugins are sourced in list order after compinit. fzf-tab must come
      # before autosuggestions, which wraps the ZLE widgets, so autosuggestions
      # is loaded here rather than via `autosuggestion.enable` (which sources
      # it ahead of all plugins).
      plugins = [
        {
          name = "fzf-tab";
          src = pkgs.zsh-fzf-tab;
          file = "share/fzf-tab/fzf-tab.plugin.zsh";
        }
        {
          name = "zsh-autosuggestions";
          src = pkgs.zsh-autosuggestions;
          file = "share/zsh-autosuggestions/zsh-autosuggestions.zsh";
        }
      ];

      # Up-arrow belongs to Atuin (bound by `atuin init`, see programs.atuin).
      initContent = ''
        zstyle ':completion:*:descriptions' format '[%d]'
        zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --icons --color=always $realpath'
        zstyle ':fzf-tab:complete:__zoxide_z:*' fzf-preview 'eza -1 --icons --color=always $realpath'

        # fkill [signal]: pick processes, kill them
        fkill() {
          local pids
          pids=$(ps -u "$USER" -o pid=,etime=,args= | fzf --multi --header='kill ''${1:-TERM}' | awk '{print $1}')
          [[ -n $pids ]] && print -r -- "$pids" | xargs kill -"''${1:-TERM}"
        }

        # fco: pick a local or remote branch (most recent first) and switch to it
        fco() {
          local branch
          branch=$(git for-each-ref --sort=-committerdate --format='%(refname:short)' refs/heads refs/remotes \
            | grep -v '/HEAD$' \
            | fzf --preview 'git log --oneline --graph --color=always -20 {}') || return
          git switch "''${branch#origin/}"
        }

        # rgf [query]: live ripgrep, open the selected match in nvim at its line
        rgf() {
          local rg="rg --column --line-number --no-heading --color=always --smart-case"
          local sel
          sel=$(FZF_DEFAULT_COMMAND="$rg ''${(qq)*}" fzf --ansi --disabled --query "$*" \
            --bind "change:reload:$rg {q} || true" \
            --delimiter : \
            --preview 'bat --color=always --highlight-line {2} {1}' \
            --preview-window '+{2}/2') || return
          nvim "+''${''${sel#*:}%%:*}" "''${sel%%:*}"
        }
      '';
    };

    programs.starship = {
      enable = true;
      enableZshIntegration = true;
      settings = {
        add_newline = true;
        character = {
          success_symbol = "[➜](bold green)";
          error_symbol = "[✗](bold red)";
        };
      };
    };

    programs.zoxide = {
      enable = true;
      enableZshIntegration = true;
      options = ["--cmd cd"];
    };

    programs.atuin = {
      enable = true;
      enableZshIntegration = true;
      settings = {
        auto_sync = true;
        update_check = false;
        sync.records = true;
        style = "compact";
        inline_height = 20;
        enter_accept = false;
        filter_mode = "global"; # Ctrl-R: every host, every session
        filter_mode_shell_up_key_binding = "host"; # Up: this machine only
        history_filter = ["^\\s*export\\s+\\S*(TOKEN|KEY|SECRET|PASSWORD)"];
      };
    };

    programs.eza = {
      enable = true;
      enableZshIntegration = false; # aliases defined above
      git = true;
      icons = "auto";
      extraOptions = [
        "--classify"
        "--group-directories-first"
        "--time-style=long-iso"
        "--group"
        "--color-scale=all"
      ];
    };

    programs.fzf = {
      enable = true;
      enableZshIntegration = true;
      historyWidget.command = ""; # Atuin used instead
      defaultCommand = "fd --type f --hidden --exclude .git";
      defaultOptions = ["--height=40%" "--layout=reverse" "--border"];
      fileWidget = {
        command = "fd --type f --hidden --exclude .git";
        options = ["--preview 'bat --color=always --style=numbers --line-range=:300 {}'"];
      };
      changeDirWidget = {
        command = "fd --type d --hidden --exclude .git";
        options = ["--preview 'eza --tree --level=2 --icons --color=always {}'"];
      };
    };

    home.packages = with pkgs; [
      bat
      bottom
      fd
      yazi
    ];
  };
}
