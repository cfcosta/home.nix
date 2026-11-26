{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dusk.system.nixos;
in
{
  config = lib.mkIf cfg.nvidia.enable {
    boot = {
      kernelParams = [ "nvidia_drm.fbdev=1" ];

      # Load the driver in the initrd. Initializing it takes 3-5s, and in
      # stage 2 no other driver finished loading until it was done, so the
      # NIC, Wi-Fi and the boot NVMe all showed up ~6s late. In the initrd
      # that time overlaps with waiting for the root disk instead, and
      # Plymouth gets the native resolution.
      initrd.kernelModules = [
        "nvidia"
        "nvidia_modeset"
        "nvidia_uvm"
        "nvidia_drm"
      ];
    };

    environment.sessionVariables = {
      GBM_BACKEND = "nvidia-drm";
      LIBVA_DRIVER_NAME = "nvidia";
      NVD_BACKEND = "direct";
      __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    };

    hardware = {
      graphics = {
        enable = true;
        extraPackages = with pkgs; [ libva-vdpau-driver ];
      };

      nvidia = {
        package = config.boot.kernelPackages.nvidiaPackages.beta;
        open = false;
        gsp.enable = true;
        forceFullCompositionPipeline = false;
        modesetting.enable = true;
        powerManagement = {
          enable = true;
          finegrained = false;
        };
      };

      nvidia-container-toolkit.enable = cfg.virtualisation.enable;
    };

    services.xserver.videoDrivers = [ "nvidia" ];

    # The generator runs `udevadm settle` first, so as a multi-user.target
    # dependency it held boot until every device was probed (~4s). Only
    # containers read the CDI spec it writes: start it with docker instead,
    # which docker-boot already brings up outside the boot path.
    systemd.services.nvidia-container-toolkit-cdi-generator =
      lib.mkIf config.hardware.nvidia-container-toolkit.enable
        {
          wantedBy = lib.mkForce [ "docker.service" ];
          before = [ "docker.service" ];
        };
  };
}
