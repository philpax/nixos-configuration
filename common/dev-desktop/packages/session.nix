# What the shared niri config, panels, and scripts run by name. Frame's nested session puts these on
# its own PATH.
{ pkgs }:
with pkgs;
[
  fuzzel # also the dmenu backend for audio-action.sh / window-action.sh
  mako
  swaybg
  volantes-cursors
  wl-clipboard
  playerctl
  libnotify
  brightnessctl
  pavucontrol
  networkmanagerapplet
]
