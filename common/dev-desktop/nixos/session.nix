{ pkgs, ... }:

let
  # Tracking the upstream flake directly rather than the nixpkgs channel build
  # (the flake's default package builds from git HEAD, so it carries newer fixes).
  pins = import ../../../lib/pins.nix;
  xwayland-satellite =
    pins.inputs.xwayland-satellite.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = [ ../base/session.nix ];

  # Niri compositor + fork/config selection: see ./niri.nix.

  environment.systemPackages = with pkgs; [
    mako
    swaybg
    anyrun # Mod+D launcher; rink plugin gives live arithmetic and unit conversion
    swaylock
    swayidle
    xwayland-satellite
    sunsetr
  ];

  # Route portal requests away from xdg-desktop-portal-gnome, which leaks
  # memory unboundedly waiting for gnome-shell on non-GNOME sessions
  # (was peaking at >100G swap before the OOM killer caught it).
  # niri's nixpkgs module forces the gnome backend into extraPortals; this
  # config keeps it installed but idle by sending real traffic to gtk/wlr.
  xdg.portal = {
    config.common = {
      "org.freedesktop.impl.portal.ScreenCast" = [ "wlr" ];
      "org.freedesktop.impl.portal.Screenshot" = [ "wlr" ];
    };
    extraPortals = [ pkgs.xdg-desktop-portal-wlr ];
  };
}
