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

    # Profiles of this basic installation CD.
    "${modulesPath}/profiles/base.nix"
    ../../profiles/installation-device.nix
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

  environment.defaultPackages = with pkgs; [
    rsync
  ];

  programs.git.enable = lib.mkDefault true;

  system.stateVersion = lib.mkDefault lib.trivial.release;
}
