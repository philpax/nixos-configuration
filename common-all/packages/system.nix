{ pkgs }:
with pkgs; [
  wget
  fastfetch
  screen
  jq
  parallel

  parted
  ntfs3g
  p7zip
  btrfs-progs

  lm_sensors

  lsof
  psmisc
  usbutils
  smartmontools
  ethtool
  bind.dnsutils
  libva-utils

  fd
  bat
  eza
  zoxide
  dust
  duf
  bottom
  procs
  delta
  tldr
  hyperfine
  tokei
  fzf
  zellij
  broot

  xdg-utils

  any-nix-shell
]
