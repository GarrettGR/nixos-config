{...}: {
  flake.modules.homeManager.zed = {
    config,
    lib,
    pkgs,
    ...
  }: let
    exe = lib.getExe';

    # Translucent, blurred backgrounds on top of the Stylix-generated theme.
    # Only where Stylix is active (NixOS hosts; the Mac has no Stylix).
    # The window base ("background") carries the alpha, matching
    # stylix.opacity.applications; layers painted over it are cleared so the
    # alpha doesn't stack, and side chrome keeps a faint base01 tint so panels
    # stay distinguishable from the editor. Popups (elevated_surface) stay
    # opaque for legibility. Hyprland's blur fills in behind.
    stylixTransparency = lib.optionalAttrs (config.lib ? stylix) (let
      c = config.lib.stylix.colors;
      alpha = opacity:
        lib.toLower (lib.fixedWidthString 2 "0"
          (lib.toHexString (builtins.floor (opacity * 255 + 0.5))));
      base = alpha config.stylix.opacity.applications;
      clear = "#00000000";
      tint = "#${c.base01}40";
    in {
      theme_overrides."Base16 ${c.scheme-name}" = {
        "background.appearance" = "blurred";
        background = "#${c.base00}${base}";

        "editor.background" = clear;
        "editor.gutter.background" = clear;
        "toolbar.background" = clear;
        "terminal.background" = clear;
        "tab.active_background" = clear;
        "title_bar.inactive_background" = clear;

        "panel.background" = tint;
        "title_bar.background" = tint;
        "status_bar.background" = tint;
        "tab_bar.background" = tint;
        "tab.inactive_background" = tint;
      };
    });

    codelldb = "${pkgs.vscode-extensions.vadimcn.vscode-lldb}/share/vscode/extensions/vadimcn.vscode-lldb/adapter/codelldb";
  in {
    programs.zed-editor = {
      enable = true;
      installRemoteServer = true;
      extensions = [
        "basher"
        "ocaml"
        "assembly"
        "fortran"
        "neocmake"
        "nix"
        "autocorrect"
        "dockerfile"
        "make"
        "git-firefly"
      ];

      extraPackages = with pkgs; [
        clang-tools
        rust-analyzer
        pyright
        ruff
        fortls
        asm-lsp
        ocamlPackages.ocaml-lsp
        nixd
        nodejs
      ];

      userSettings =
        {
          edit_predictions.provider = "zed";
          agent = {
            model_parameters = [];
            # default_model = {
            #   provider = "copilot_chat";
            #   model = "claude-3.7-sonnet-thought";
            # };
            dock = "right";
          };

          telemetry = {
            metrics = false;
            diagnostics = false;
          };

          vim_mode = true;
          base_keymap = "VSCode";
          confirm_quit = false;

          tab_size = 2;
          hard_tabs = false;

          auto_update = false;

          node = {
            path = lib.getExe pkgs.nodejs;
            npm_path = exe pkgs.nodejs "npm";
          };

          load_direnv = "shell_hook";

          format_on_save = "on";

          terminal = {
            shell = "system";
            working_directory = "current_project_directory";
            detect_venv = {
              on = {
                directories = [".venv" "venv" ".env" "env"];
                activate_script = "default";
              };
            };
          };

          colorize_brackets = true;
          redact_private_values = true;
          use_smartcase_search = true;

          minimap = {
            show = "always";
            display_in = "all_editors";
          };
          toolbar.code_actions = true;

          tabs = {
            file_icons = true;
            git_status = true;
            show_diagnostics = "all";
          };

          project_panel.dock = "left";
          git_panel = {
            dock = "left";
            tree_view = true;
            status_style = "label_color";
          };
          git.inline_blame.show_commit_summary = true;
          collaboration_panel.button = false;
          relative_line_numbers = "wrapped";

          bottom_dock_layout = "contained";
          # ui_font_size = lib.mkForce 12;
          # buffer_font_size = lib.mkForce 14;

          lsp = {
            clangd.binary = {
              path = exe pkgs.clang-tools "clangd";
              arguments = ["--background-index" "--clang-tidy"];
            };
            rust-analyzer = {
              binary.path = exe pkgs.rust-analyzer "rust-analyzer";
              settings.check.command = "clippy";
            };
            pyright = {
              binary = {
                path = exe pkgs.pyright "pyright-langserver";
                arguments = ["--stdio"];
              };
              settings.python.analysis.typeCheckingMode = "basic";
            };
            ruff.binary = {
              path = exe pkgs.ruff "ruff";
              arguments = ["server"];
            };
            fortls.binary.path = exe pkgs.fortls "fortls";
            asm-lsp.binary.path = exe pkgs.asm-lsp "asm-lsp";
            ocamllsp.binary.path = exe pkgs.ocamlPackages.ocaml-lsp "ocamllsp";
            nixd.binary.path = exe pkgs.nixd "nixd";
          };

          languages."Python".formatter.language_server.name = "ruff";

          languages."Nix".language_servers = ["nixd" "!nil"];

          dap.CodeLLDB.binary = codelldb;

          agent_servers."Claude Code".command = exe pkgs.claude-agent-acp "claude-agent-acp";
        }
        // stylixTransparency;
    };
  };
}
