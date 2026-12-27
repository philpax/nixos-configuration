# What the dotfiles' scripts and bar plugin run by name. Frame's nested session puts these on its own
# PATH.
{ pkgs }:
with pkgs;
[
  fuzzel # also the dmenu backend for audio-action.sh / window-action.sh
  volantes-cursors
  wl-clipboard
  playerctl
  libnotify
  brightnessctl
  pavucontrol
  networkmanagerapplet
  curl
  jq
  python3
  wf-recorder
]
