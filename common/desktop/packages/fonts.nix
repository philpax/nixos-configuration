{ pkgs }:
with pkgs;
[
  corefonts
  noto-fonts
  noto-fonts-cjk-sans
  noto-fonts-color-emoji
  liberation_ttf
  dejavu_fonts
  ubuntu-classic
  ipafont
  iosevka
  font-awesome
  nerd-fonts.meslo-lg
  (import ../../../lib/pins.nix).inputs.cozette.packages.${stdenv.hostPlatform.system}.default
]
