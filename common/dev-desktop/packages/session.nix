# What the shared niri config, panels, and scripts run by name. Frame's nested session puts these on
# its own PATH.
{ pkgs }:
import ../base/packages.nix { inherit pkgs; }
++ (with pkgs; [
  mako
  swaybg
])
