# Stands in for a machine's /etc/nixos/hardware-configuration.nix in tests/check-hosts.py.
{
  fileSystems."/" = {
    device = "/dev/disk/by-label/stub-root";
    fsType = "btrfs";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/stub-boot";
    fsType = "vfat";
  };
  nixpkgs.hostPlatform = "x86_64-linux";
}
