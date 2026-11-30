{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (builtins) attrNames concatStringsSep;
  inherit (lib)
    getExe
    mkForce
    mkMerge
    mkOrder
    ;

  completeAliases = map (alias: "complete -F _complete_alias ${alias}") (
    attrNames config.programs.bash.shellAliases
  );
in
{
  imports = [
    inputs.catppuccin.homeModules.catppuccin

    ./git.nix
    ./jujutsu.nix
  ];

  config = {
    catppuccin = {
      enable = true;
      autoEnable = true;
      nvim.enable = false;
      starship.enable = false;
    };

    fonts.fontconfig.enable = true;

    home = {
      inherit (config.dusk) username;

      homeDirectory = mkForce config.dusk.folders.home;

      stateVersion = "26.05";
    };

    manual = {
      manpages.enable = true;
      json.enable = true;
      html.enable = true;
    };

    news.display = "show";

    programs = {
      atuin = {
        enable = true;

        # Home Manager's bash integration unconditionally sources
        # bash-preexec.sh, which clashes with ble.sh. We initialize Atuin
        # manually after ble.sh so Atuin uses ble.sh's native preexec backend.
        enableBashIntegration = false;

        flags = [ "--disable-up-arrow" ];

        settings = {
          auto_sync = false;
          update_check = false;
          style = "compact";
          show_help = false;
        };
      };

      bash = {
        enable = true;
        enableCompletion = true;

        shellAliases = {
          ack = "rg";
          bc = "eva";
          cat = "bat --decorations=never";
          htop = "btop";
          j = "jj";
          jc = "jj commit";
          jd = "jj diff";
          jl = "jj log --no-pager --ignore-working-copy";
          ll = mkForce "lsd -l -A";
          ls = mkForce "lsd -l";
          vi = "nvim";
          vim = "nvim";
        };

        sessionVariables = {
          COLORTERM = "truecolor";
          EDITOR = "${config.programs.neovim.package}/bin/nvim";
          CDPATH = ".:${config.dusk.folders.code}:${config.dusk.folders.home}";
          MANPAGER = "${pkgs.less}/bin/less -s -M +Gg";
          MAN_PAGER = "sh -c 'col -bx | bat -l man -p'";
        };

        historySize = 1000000;
        historyFileSize = 1000000;
        historyControl = [ ];
        historyIgnore = [ ];

        shellOptions = [
          # Default options from home-manager
          "histappend"
          "checkwinsize"
          "extglob"
          "globstar"
          "checkjobs"

          # Custom Options
          "cdspell" # Correct transpositions and other minor details from `cd DIR` command.
          "dotglob" # Include hidden files in glob (*).
          "extglob" # Extra-special pattern matching in the shell.
          "cmdhist" # Flatten multiple-line commands into the same history entry.
          "no_empty_cmd_completion" # Don't complete when I haven't typed anything.
          "shift_verbose" # Let me know if I shift stupidly.
        ];

        initExtra = mkMerge [
          # Load ble.sh early (before completion, ghostty, starship, direnv,
          # zoxide, and atuin) and attach it at the very end of ~/.bashrc.
          (mkOrder 50 ''
            if [[ :$SHELLOPTS: =~ :(vi|emacs): ]]; then
              source -- "${pkgs.blesh}/share/blesh/ble.sh" --noattach
            fi
          '')

          ''
            . ${pkgs.complete-alias}/bin/complete_alias
            ${concatStringsSep "\n" completeAliases}

            if [ "$(uname -s)" == "Darwin" ]; then
              export PATH="/run/current-system/sw/bin:$PATH:/opt/homebrew/bin"
            fi

            # shellcheck disable=SC2086
            [ -f $HOME/dusk-env.sh ] && . $HOME/dusk-env.sh
          ''

          # Initialize Atuin after ble.sh so Atuin attaches to ble.sh's preexec
          # backend instead of bash-preexec.sh.
          (mkOrder 1600 ''
            if [[ :$SHELLOPTS: =~ :(vi|emacs): ]]; then
              eval "$(${getExe config.programs.atuin.package} init bash --disable-up-arrow)"
            fi
          '')

          # Configure ble.sh after starship and zoxide have registered their
          # functions, then attach ble.sh as the final step of ~/.bashrc.
          (mkOrder 9999 ''
            if [[ ''${BLE_VERSION-} ]]; then
              bleopt color_scheme=catppuccin_mocha
              bleopt history_share=1
              bleopt prompt_ps1_transient=same-dir:trim
              bleopt complete_menu_style=desc
              bleopt complete_menu_filter=1
              bleopt exec_errexit_mark=
              bleopt exec_elapsed_mark=
              bleopt exec_exit_mark=
              bleopt prompt_eol_mark=

              # ble.sh reloads shared history in history-prev, but not inside
              # history-search (which ~/.inputrc binds Up/Down/Ctrl-P/Ctrl-N to).
              ble/function#advice before ble/widget/history-search '[[ $bleopt_history_share ]] && ble/builtin/history/option:n'

              ble-import -d contrib/integration/nix-completion
              ble-import -d contrib/integration/zoxide

              ble-attach
            fi
          '')
        ];
      };

      bat.enable = true;

      btop = {
        enable = true;

        settings = {
          true_color = true;
          vim_keys = true;
        };
      };

      direnv = {
        enable = true;

        nix-direnv.enable = true;

        config.global = {
          load_dotenv = true;
          hide_env_diff = true;
          strict_env = true;
        };
      };

      gpg.enable = true;
      home-manager.enable = true;
      jq.enable = true;
      nix-index.enable = true;

      lsd = {
        enable = true;

        settings = {
          blocks = [
            "permission"
            "user"
            "size"
            "git"
            "name"
          ];
          icons.theme = "fancy";
          ignore-globs = [
            ".direnv"
            ".git"
            ".hg"
            ".jj"
            "target"
          ];
          permission = "rwx";
        };
      };

      neovim = {
        enable = true;
        package = pkgs.nightvim;
      };

      readline = {
        enable = true;

        extraConfig = ''
          # If there's more than one completion for an input, list all options immediately
          # instead of waiting for a second input.
          set show-all-if-ambiguous on

          # Use arrow keys to search history from cursor position
          "\e[A":history-search-backward
          "\e[B":history-search-forward

          # Do the same for Ctrl-P and Ctrl-N
          "\C-p":history-search-backward
          "\C-n":history-search-forward
        '';
      };

      ssh.matchBlocks."*".hashKnownHosts = true;
      zoxide.enable = true;
    };

    xdg = {
      enable = true;

      configFile."pgcli/config".text = ''
        max_field_width = 
        less_chatty = True
      '';
    };
  };
}
