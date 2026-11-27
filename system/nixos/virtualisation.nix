{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) mkIf optionals;
  cfg = config.dusk.system.nixos.virtualisation;
in
{
  config = mkIf cfg.enable {
    environment.systemPackages = with pkgs; optionals cfg.docker.enable [ docker-compose ];

    virtualisation = {
      docker = {
        # Run Docker rootless instead of as a root daemon. Being in the rootful
        # `docker` group grants silent passwordless root, and rootful Docker's
        # iptables FORWARD rules bypass nixos-fw and expose published ports to
        # the LAN. Rootless runs as a systemd user service (auto-started at boot
        # when user lingering is enabled), scopes containers to the user
        # namespace, and routes published ports through nixos-fw.
        enable = false;

        rootless = {
          inherit (cfg.docker) enable;
          setSocketVariable = true;
        };
      };

      libvirtd = {
        inherit (cfg.libvirt) enable;

        # The default "suspend" writes each running guest's RAM to disk at
        # shutdown, so shutdown takes as long as that write. Shut guests down
        # cleanly instead; none of them needs its in-memory state kept.
        onShutdown = "shutdown";
      };
    };

    # NixOS's virtualisation.docker.autoPrune only wires up a timer for the
    # rootful system service, so mirror it as a user timer for rootless Docker.
    systemd.user = mkIf cfg.docker.enable {
      services.docker-prune = {
        description = "Prune rootless Docker resources";
        after = [ "docker.service" ];
        requires = [ "docker.service" ];
        unitConfig.ConditionUser = "!root";
        serviceConfig = {
          Type = "oneshot";
          Environment = "DOCKER_HOST=unix://%t/docker.sock";
          ExecStart = "${lib.getExe config.virtualisation.docker.rootless.package} system prune -f";
        };
      };

      timers.docker-prune = {
        description = "Weekly prune of rootless Docker resources";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "weekly";
          Persistent = true;
        };
      };
    };

    users.users.${config.dusk.username}.extraGroups = optionals cfg.libvirt.enable [ "libvirtd" ];
  };
}
