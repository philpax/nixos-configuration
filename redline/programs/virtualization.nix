{ config, pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    qemu

    wineWow64Packages.stable
    winetricks
  ];
}
