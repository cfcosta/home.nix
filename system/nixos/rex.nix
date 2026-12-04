{ config, lib, ... }:
let
  inherit (lib) mkIf;
  cfg = config.dusk.shell.rex;
  networking = config.dusk.system.nixos.networking;
in
{
  config = mkIf (config.dusk.system.nixos.enable && cfg.enable) {
    assertions = [
      {
        assertion = networking.tailscale.enable;
        message = "dusk.shell.rex needs Tailscale: Rex only listens on the tailnet.";
      }
    ];

    services.rex = {
      enable = true;

      # The primary listener stays the local Unix socket (/run/rex/server.sock,
      # mode 0660 for the rex group). The only network listener is bound to
      # this host's tailnet addresses and identified by tailscaled, so nothing
      # is reachable from the LAN or the internet. No plain TCP listener, no
      # anonymous callers, and no firewall ports opened.
      extraListen = [ "tailnet://:7297" ];
      allowAnonymous = false;
      openFirewall = false;
    };

    users.users.${config.dusk.username}.extraGroups = [ "rex" ];
  };
}
