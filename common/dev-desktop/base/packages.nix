# What the shared scripts and any shell run by name.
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
]
