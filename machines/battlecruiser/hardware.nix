{ inputs, ... }: {
  imports = with inputs.nixos-hardware.nixosModules; [
    common-cpu-amd
    common-pc-ssd
  ];

  config = {
    boot = {
      initrd.kernelModules = [ "kvm-amd" ];

      # The 7950X3D's Radeon 610M has nothing plugged into it; every display
      # is on the RTX. Not loading amdgpu keeps it from initializing alongside
      # the NVIDIA driver at boot.
      blacklistedKernelModules = [ "amdgpu" ];
    };

    fileSystems = {
      "/" = {
        device = "/dev/disk/by-uuid/267a2e89-f17c-4ae8-ba84-709fda2a95aa";
        fsType = "ext4";
      };

      "/boot" = {
        device = "/dev/disk/by-uuid/0B55-0450";
        fsType = "vfat";
      };

      "/media" = {
        device = "/dev/disk/by-uuid/12cdcfc5-77b8-4182-994d-a081c22669dd";
        fsType = "ext4";
      };
    };

    swapDevices = [ ];

    # No disk swap: compressed swap in RAM gives build spikes somewhere to go
    # before the OOM killer.
    zramSwap.enable = true;

    nix.settings = {
      max-jobs = "auto";
      cores = 0;
    };
  };
}
