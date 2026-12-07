# This module contains the basic configuration for building a NixOS
# installation CD.
{
  config,
  modulesPath,
  lib,
  options,
  pkgs,
  ...
}:
{
  imports = [
    ./iso-image.nix
    "${modulesPath}/profiles/base.nix"
    ./deployment-device.nix
  ];

  hardware.enableAllHardware = true;

  # Adds terminus_font for people with HiDPI displays
  console.packages = options.console.packages.default ++ [ pkgs.terminus_font ];

  # EFI booting
  isoImage.makeEfiBootable = true;

  # USB booting
  isoImage.makeUsbBootable = true;

  # Add Memtest86+ to the CD.
  boot.loader.grub.memtest86.enable = true;

  # Enable plymouth
  boot.plymouth.enable = true;

  services.xserver.enable = true;

  # KDE complains if power management is disabled (to be precise, if
  # there is no power management backend such as upower).
  powerManagement.enable = true;

  environment.defaultPackages = with pkgs; [
    rsync
    # Include gparted for partitioning disks.
    gparted

    # Include some editors.
    vim
    nano

    # Firefox for reading the manual.
    firefox

    mesa-demos
  ];

  programs.git.enable = lib.mkDefault true;

  system.stateVersion = lib.mkDefault lib.trivial.release;
}

