{ pkgs, ... }:

let
  # 0WD0's niri fork (wd/vertical-layout branch): two-dimensional layouting for vertical monitors.
  version = "26.04-fork-2026-04-28";
  src = pkgs.fetchFromGitHub {
    owner = "0WD0";
    repo = "niri";
    rev = "49fe5ed546ae938829842d7e259b4bb5175d40c6";
    hash = "sha256-WYYnuQhxiqBGs3+Dgz05nHzAVAAFwy+0yaFYo06u7Og=";
  };
in
{
  services.displayManager.sddm.wayland.enable = true;
  programs.xwayland.enable = true;
  programs.niri = {
    enable = true;
    package = pkgs.niri.overrideAttrs (_: {
      inherit version src;
      cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
        inherit src;
        name = "niri-${version}-vendor";
        hash = "sha256-gfnalA3qI3a9h3PvsxgQLCrzapfjLLkxhTMJpwRh+ro=";
      };
      # The fork's binary still reports `niri 26.04`, which is not the version above.
      doInstallCheck = false;
    });
  };
}
