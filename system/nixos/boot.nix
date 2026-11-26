{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) mkIf;
in
{
  config = mkIf config.dusk.system.nixos.bootloader.enable {
    boot = {
      loader = {
        efi.canTouchEfiVariables = true;

        # The default 5s menu wait was the single largest fixed cost in boot.
        # Holding a key during boot still brings the menu up.
        timeout = lib.mkDefault 1;

        systemd-boot = {
          enable = lib.mkDefault true;

          # The initrd carries the NVIDIA driver and GSP firmware (~211 MB),
          # so three generations no longer fit on a 511 MB ESP.
          configurationLimit = lib.mkDefault 2;
          memtest86.enable = true;
        };
      };

      plymouth.enable = true;
    };

    environment.systemPackages = with pkgs; [ efibootmgr ];

    hardware = {
      enableRedistributableFirmware = true;
      enableAllFirmware = true;

      cpu = {
        amd.updateMicrocode = true;
        intel.updateMicrocode = true;
      };
    };
  };
}
