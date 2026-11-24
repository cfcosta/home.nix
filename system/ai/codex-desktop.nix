# The Codex desktop app, on darwin only, from the official `codex-app` cask.
#
# Linux used the community repackaging at
# https://github.com/ilysenko/codex-desktop-linux, but at ~2.2 GB it was one of
# the largest paths in the NixOS closure, so it was dropped there.
{ flavor, lib, ... }: {
  config = lib.optionalAttrs (flavor != "nixos") {
    homebrew = {
      enable = true;
      casks = [ "codex-app" ];
    };
  };
}
