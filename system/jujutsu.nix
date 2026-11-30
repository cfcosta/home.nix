{ config, pkgs, ... }:
let
  inherit (pkgs) dusk-treefmt runCommand writeShellApplication;

  # dusk-treefmt bakes `--tree-root-file=flake.nix`, which fails in non-flake
  # repos and conflicts with `--tree-root`. Strip that flag so the fallback
  # wrapper can target any jj workspace root.
  treefmt = runCommand "jujutsu-treefmt" { } ''
    mkdir -p $out/bin
    sed '/--tree-root-file=/d' ${dusk-treefmt}/bin/treefmt > $out/bin/treefmt
    chmod +x $out/bin/treefmt
  '';

  jjFixFormatter = writeShellApplication {
    name = "jj-fix-formatter";

    # Deliberately omit pkgs.nix so we do not shadow Determinate Nix on PATH
    # (which causes unknown-setting warnings and bypasses its config/cache).
    runtimeInputs = [
      pkgs.coreutils
      treefmt
    ];

    text = ''
      root="''${1%/}"
      path="$2"
      system="${pkgs.stdenv.hostPlatform.system}"

      input_file="$(mktemp)"
      stdout_file="$(mktemp)"
      stderr_file="$(mktemp)"
      tmp_dir=""
      held_lock=""

      cleanup() {
        if [ -n "$held_lock" ]; then
          rmdir "$held_lock" 2>/dev/null || true
        fi
        if [ -n "$tmp_dir" ]; then
          rm -rf "$tmp_dir"
        fi
        rm -f "$input_file" "$stdout_file" "$stderr_file"
      }
      trap cleanup EXIT

      cat >"$input_file"

      find_nix() {
        local candidate
        if candidate="$(command -v nix 2>/dev/null)"; then
          printf '%s\n' "$candidate"
          return 0
        fi
        for candidate in /run/current-system/sw/bin/nix /nix/var/nix/profiles/default/bin/nix; do
          if [ -x "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
          fi
        done
        return 1
      }

      find_flake_dir() {
        local dir="$1"

        while true; do
          if [ -f "$dir/flake.nix" ]; then
            printf '%s\n' "$dir"
            return 0
          fi

          if [ "$dir" = "$root" ] || [ "$dir" = "/" ]; then
            return 1
          fi

          dir="$(dirname "$dir")"
        done
      }

      # Resolve a flake's formatter binary once per `jj fix` invocation (keyed
      # by $PPID + flake dir) so parallel workers do not spawn N concurrent
      # `nix` processes or fight over Nix's eval cache SQLite database.
      resolved_formatter=""
      resolve_formatter_bin() {
        local flake_dir="$1"
        local nix_bin="$2"
        local cache_dir key cache_file lock_dir out_path main_prog f
        local bins=()

        cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/jj-fix-formatter"
        mkdir -p "$cache_dir"

        key="$(printf '%s' "$flake_dir" | sha256sum | cut -d' ' -f1)"
        cache_file="$cache_dir/ppid-$PPID-$key"
        lock_dir="$cache_file.lock"

        if [ -f "$cache_file" ]; then
          resolved_formatter="$(cat "$cache_file")"
          return 0
        fi

        local waited=0
        while ! mkdir "$lock_dir" 2>/dev/null; do
          if [ -f "$cache_file" ]; then
            resolved_formatter="$(cat "$cache_file")"
            return 0
          fi
          waited=$((waited + 1))
          if [ "$waited" -ge 1200 ]; then
            rmdir "$lock_dir" 2>/dev/null || true
            break
          fi
          sleep 0.05
        done
        held_lock="$lock_dir"

        if [ -f "$cache_file" ]; then
          rmdir "$lock_dir" 2>/dev/null || true
          held_lock=""
          resolved_formatter="$(cat "$cache_file")"
          return 0
        fi

        # Clean up cache entries left behind by finished `jj` processes.
        local stale old_pid
        for stale in "$cache_dir"/ppid-*; do
          [ -e "$stale" ] || continue
          old_pid="''${stale##*/ppid-}"
          old_pid="''${old_pid%%-*}"
          if [ -n "$old_pid" ] && [ "$old_pid" != "$PPID" ] && ! kill -0 "$old_pid" 2>/dev/null; then
            rm -rf "$stale"
          fi
        done

        if ! out_path="$(
          cd "$flake_dir"
          "$nix_bin" \
            --option warn-dirty false \
            build \
            --no-link \
            --no-write-lock-file \
            --print-out-paths \
            ".#formatter.$system" \
            2>"$stderr_file"
        )"; then
          local stderr
          stderr="$(cat "$stderr_file")"
          case "$stderr" in
            *"does not provide attribute 'formatter."* | *"does not provide attribute 'packages."* | *"attribute 'formatter."*)
              printf '%s\n' "__NONE__" >"$cache_file.tmp"
              mv "$cache_file.tmp" "$cache_file"
              rmdir "$lock_dir" 2>/dev/null || true
              held_lock=""
              resolved_formatter="__NONE__"
              return 0
              ;;
            *)
              if [ -n "$stderr" ]; then
                printf '%s\n' "$stderr" >&2
              fi
              return 1
              ;;
          esac
        fi

        out_path="$(printf '%s\n' "$out_path" | head -n 1)"

        if [ -d "$out_path/bin" ]; then
          for f in "$out_path/bin"/*; do
            if [ -f "$f" ] && [ -x "$f" ]; then
              bins+=("$f")
            fi
          done
        fi

        local bin_candidate=""
        if [ "''${#bins[@]}" -eq 1 ]; then
          bin_candidate="''${bins[0]}"
        else
          if main_prog="$(
            cd "$flake_dir"
            "$nix_bin" \
              --option warn-dirty false \
              eval \
              --raw \
              --no-write-lock-file \
              ".#formatter.$system.meta.mainProgram" \
              2>/dev/null
          )" && [ -n "$main_prog" ] && [ -x "$out_path/bin/$main_prog" ]; then
            bin_candidate="$out_path/bin/$main_prog"
          elif [ "''${#bins[@]}" -gt 0 ]; then
            bin_candidate="''${bins[0]}"
          fi
        fi

        if [ -z "$bin_candidate" ]; then
          bin_candidate="__NONE__"
        fi

        printf '%s\n' "$bin_candidate" >"$cache_file.tmp"
        mv "$cache_file.tmp" "$cache_file"
        rmdir "$lock_dir" 2>/dev/null || true
        held_lock=""
        resolved_formatter="$bin_candidate"
        return 0
      }

      run_formatter() {
        local bin="$1"
        local work_dir="$2"
        local rel_path="$3"
        local name
        name="$(basename "$bin")"

        case "$name" in
          treefmt)
            (
              cd "$work_dir"
              NO_COLOR=1 TREEFMT_VERBOSE=0 \
                "$bin" --quiet --no-cache --stdin "$rel_path" \
                <"$input_file" \
                >"$stdout_file" \
                2>"$stderr_file"
            )
            ;;

          oxfmt)
            if (
              cd "$work_dir"
              "$bin" --stdin-filepath="$rel_path" \
                <"$input_file" \
                >"$stdout_file" \
                2>"$stderr_file"
            ); then
              return 0
            fi

            case "$(cat "$stderr_file")" in
              *"Unsupported file type for stdin-filepath"*)
                cp "$input_file" "$stdout_file"
                : >"$stderr_file"
                return 0
                ;;
              *)
                return 1
                ;;
            esac
            ;;

          alejandra)
            case "$rel_path" in
              *.nix)
                (
                  cd "$work_dir"
                  "$bin" --quiet - \
                    <"$input_file" \
                    >"$stdout_file" \
                    2>"$stderr_file"
                )
                ;;
              *)
                cp "$input_file" "$stdout_file"
                return 0
                ;;
            esac
            ;;

          nixfmt | nixfmt-rfc-style)
            case "$rel_path" in
              *.nix)
                (
                  cd "$work_dir"
                  "$bin" --filename="$rel_path" \
                    <"$input_file" \
                    >"$stdout_file" \
                    2>"$stderr_file"
                )
                ;;
              *)
                cp "$input_file" "$stdout_file"
                return 0
                ;;
            esac
            ;;

          nixpkgs-fmt)
            case "$rel_path" in
              *.nix)
                (
                  cd "$work_dir"
                  "$bin" \
                    <"$input_file" \
                    >"$stdout_file" \
                    2>"$stderr_file"
                )
                ;;
              *)
                cp "$input_file" "$stdout_file"
                return 0
                ;;
            esac
            ;;

          prettier)
            if (
              cd "$work_dir"
              "$bin" --stdin-filepath "$rel_path" \
                <"$input_file" \
                >"$stdout_file" \
                2>"$stderr_file"
            ); then
              return 0
            fi

            case "$(cat "$stderr_file")" in
              *"No parser could be inferred"*)
                cp "$input_file" "$stdout_file"
                : >"$stderr_file"
                return 0
                ;;
              *)
                return 1
                ;;
            esac
            ;;

          biome)
            (
              cd "$work_dir"
              "$bin" format --stdin-file-path="$rel_path" \
                <"$input_file" \
                >"$stdout_file" \
                2>"$stderr_file"
            )
            ;;

          rustfmt)
            case "$rel_path" in
              *.rs)
                (
                  cd "$work_dir"
                  "$bin" \
                    <"$input_file" \
                    >"$stdout_file" \
                    2>"$stderr_file"
                )
                ;;
              *)
                cp "$input_file" "$stdout_file"
                return 0
                ;;
            esac
            ;;

          ruff)
            case "$rel_path" in
              *.py | *.pyi)
                (
                  cd "$work_dir"
                  "$bin" format --stdin-filename "$rel_path" - \
                    <"$input_file" \
                    >"$stdout_file" \
                    2>"$stderr_file"
                )
                ;;
              *)
                cp "$input_file" "$stdout_file"
                return 0
                ;;
            esac
            ;;

          *)
            # Generic fallback: `nix fmt` formatters follow the in-place
            # `<formatter> <file>` contract. Format a temp copy preserving
            # relative path/extension so we never mutate the working tree.
            tmp_dir="$(mktemp -d)"
            local tmp_file="$tmp_dir/$rel_path"
            mkdir -p "$(dirname "$tmp_file")"
            cp "$input_file" "$tmp_file"
            if (
              cd "$work_dir"
              "$bin" "$tmp_file" >/dev/null 2>"$stderr_file"
            ); then
              cp "$tmp_file" "$stdout_file"
              return 0
            fi
            return 1
            ;;
        esac
      }

      start_dir="$(dirname "$root/$path")"
      if flake_dir="$(find_flake_dir "$start_dir")" && nix_bin="$(find_nix)"; then
        format_path="$path"
        if [ "$flake_dir" != "$root" ]; then
          flake_prefix="''${flake_dir#"$root"/}"
          format_path="''${path#"$flake_prefix"/}"
        fi

        if ! resolve_formatter_bin "$flake_dir" "$nix_bin"; then
          exit 1
        fi

        if [ "$resolved_formatter" != "__NONE__" ]; then
          if run_formatter "$resolved_formatter" "$flake_dir" "$format_path"; then
            cat "$stdout_file"
            exit 0
          fi

          stderr="$(cat "$stderr_file")"
          if [ -n "$stderr" ]; then
            printf '%s\n' "$stderr" >&2
          fi
          exit 1
        fi
      fi

      cd "$root"
      exec env NO_COLOR=1 TREEFMT_VERBOSE=0 \
        treefmt --tree-root "$root" --quiet --no-cache --stdin "$path" <"$input_file"
    '';
  };
in
{
  config = {
    home = {
      file.".config/rustfmt/rustfmt.toml".text = ''
        edition = "2024"

        reorder_imports = true
        imports_granularity = "Crate"
        imports_layout = "HorizontalVertical"
        max_width = 102
        group_imports = "StdExternalCrate"
        trailing_comma = "Vertical"
        trailing_semicolon = true
      '';

      packages = with pkgs; [ jjui ];
    };

    programs.jujutsu = {
      enable = true;

      settings = {
        aliases = {
          amend = [ "squash" ];

          my-remotes = [
            "log"
            "-r"
            "my(upstreams)"
          ];
          remotes = [
            "log"
            "-r"
            "upstreams"
          ];
          sync-main = [
            "rebase"
            "-s"
            "roots(main@origin)..trunk-"
            "-d"
            "main"
            "--skip-emptied"
          ];
          update-trunk = [
            "rebase"
            "-s"
            "trunk"
            "-d"
            "main"
            "-d"
            "all:heads(my(upstreams))"
            "--skip-emptied"
          ];
          xl = [
            "log"
            "-r"
            "::mine() | ::remote_bookmarks()"
          ];
        };

        fix.tools.treefmt = {
          command = [
            "${jjFixFormatter}/bin/jj-fix-formatter"
            "$root"
            "$path"
          ];

          patterns = [
            "glob:'**/*.cjs'"
            "glob:'**/*.css'"
            "glob:'**/*.cts'"
            "glob:'**/*.html'"
            "glob:'**/*.js'"
            "glob:'**/*.json'"
            "glob:'**/*.jsonc'"
            "glob:'**/*.jsx'"
            "glob:'**/*.lua'"
            "glob:'**/*.mjs'"
            "glob:'**/*.mts'"
            "glob:'**/*.nix'"
            "glob:'**/*.py'"
            "glob:'**/*.pyi'"
            "glob:'**/*.rs'"
            "glob:'**/*.scss'"
            "glob:'**/*.sh'"
            "glob:'**/*.toml'"
            "glob:'**/*.ts'"
            "glob:'**/*.tsx'"
            "glob:'**/*.yaml'"
            "glob:'**/*.yml'"
          ];
        };

        git = {
          private-commits = "private | trunk";
          git-push-bookmark = "\"cfcosta/\" ++ change_id.short()";
        };

        revset-aliases = {
          upstreams = ''
            tracked_remote_bookmarks() ~ ::main@origin
          '';

          "clean(a)" = "a ~ conflicts()";
          "broken(a)" = "a & conflicts()";
          "my(a)" = "a & mine()";

          private = "description(glob:'wip:*') | description(glob:'private:*') | trunk::";
          trunk = ''bookmarks("trunk") & mine()'';
        };

        snapshot.max-new-file-size = "10MiB";

        signing = {
          behavior = "own";
          backend = "gpg";
        };

        template-aliases = {
          "format_short_signature(signature)" = "signature.email()";
          "format_short_id(id)" = "id.shortest()";
        };

        user = {
          inherit (config.dusk) name;
          email = config.dusk.emails.primary;
        };

        ui = {
          default-command = [ "status" ];
          diff-editor = ":builtin";
          diff-formatter = ":git";
          editor = "nvim";
          pager = "delta";
          revsets-use-glob-by-default = true;
        };
      };
    };
  };
}
