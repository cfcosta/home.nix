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
        inherit (cfg.docker) enable;
        autoPrune.enable = true;

        # Upstream's docker.service is After=network-online.target, which no
        # drop-in can undo. When multi-user.target pulled it in directly, boot
        # waited for NetworkManager-wait-online plus docker's own startup
        # (~5s). docker-boot below starts it outside the boot path instead.
        enableOnBoot = false;
      };

      libvirtd = {
        inherit (cfg.libvirt) enable;

        # The default "suspend" writes each running guest's RAM to disk at
        # shutdown, so shutdown takes as long as that write. Shut guests down
        # cleanly instead; none of them needs its in-memory state kept.
        onShutdown = "shutdown";
      };
    };

    # Still bring docker up at boot, so containers with restart policies come
    # back without waiting for the first socket access. multi-user.target only
    # orders itself after units it wants directly. It waits for this no-op,
    # and docker (wanted by the no-op, with no ordering) starts in parallel.
    systemd.services.docker-boot = mkIf cfg.docker.enable {
      description = "Start Docker at boot without blocking it";
      wantedBy = [ "multi-user.target" ];
      wants = [ "docker.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.coreutils}/bin/true";
      };
    };

    users.users.${config.dusk.username}.extraGroups =
      optionals cfg.libvirt.enable [ "libvirtd" ] ++ optionals cfg.docker.enable [ "docker" ];
  };
}
