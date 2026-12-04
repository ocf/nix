# Hardware configuration for Old PC's from before 2024 upgrade with:
# Currently used only for the bluray machine - melange previously called plague
# But should be useable on other similar hosts
# - ASUSTek Computer H81I-PLUS
# - Intel i7-4770
# Requires filesystems to be labeled with `nixos` and `boot`.

{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ehci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
    "sr_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/boot";
    fsType = "vfat";
    options = [
      "fmask=0022"
      "dmask=0022"
    ];
  };

  swapDevices = [ ];

  # allow users to burn CDs with k3b (creates wrappers)
  # see https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/programs/k3b.nix
  # k3b is configured to use these wrappers in `skel/.config/k3brc`
  programs.k3b.enable = true;
  security.wrappers = {
    cdrdao.group = lib.mkForce "ocf";
    cdrecord.group = lib.mkForce "ocf";
  };
  users.groups.ocf.gid = 1000;

  # Enables DHCP on each ethernet and wireless interface. In case of scripted networking
  # (the default) this is the recommended approach. When using systemd-networkd it's
  # still possible to use this option, but it's recommended to use it in conjunction
  # with explicit per-interface declarations with `networking.interfaces.<interface>.useDHCP`.
  networking.useDHCP = lib.mkDefault true;
  # networking.interfaces.enp4s0.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
