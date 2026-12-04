{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (lib) mkIf mkOption types;
  cfg = config.dusk.shell.rex;
in
{
  options.dusk.shell.rex.enable = mkOption {
    type = types.bool;
    default = true;
    description = "Whether or not to enable the Rex terminal multiplexer";
  };

  config = mkIf cfg.enable {
    home-manager.users.${config.dusk.username} = _: {
      imports = [ inputs.rex.homeManagerModules.default ];

      programs = {
        rex.enable = true;

        # programs.rex adds its ssh guard (TERM=xterm-rex -> xterm-256color)
        # to ~/.ssh/config, which home-manager only writes with this on.
        ssh = {
          enable = true;
          enableDefaultConfig = false;

          matchBlocks = {
            drone = {
              hostname = "drone";
              user = "cfcosta";
              extraOptions = {
                RemoteCommand = "/Users/cfcosta/.nix-profile/bin/bash -i -l";
                RequestTTY = "force";
              };
            };

            drone-local = {
              hostname = "10.0.0.31";
              user = "cfcosta";
              extraOptions = {
                RemoteCommand = "/Users/cfcosta/.nix-profile/bin/bash -i -l";
                RequestTTY = "force";
              };
            };
          };
        };
      };
    };
  };
}
