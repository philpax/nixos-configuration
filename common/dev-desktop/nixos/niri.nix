{ pkgs, ... }:

let
  # A niri fork with two-dimensional layouting for vertical monitors.
  inherit ((import ../../../lib/pins.nix).inputs) biri;
in
{
  services.displayManager.sddm.wayland.enable = true;
  programs.xwayland.enable = true;
  programs.niri = {
    enable = true;
    package = (biri.overlays.default pkgs pkgs).niri;
  };
}
