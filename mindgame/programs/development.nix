{ pkgs, ... }:

let
  unstable = import ../../lib/nixpkgs-unstable.nix {
    system = pkgs.stdenv.hostPlatform.system;
  };
in
{
  environment.systemPackages = [
    # Stable's rerun is 0.32; unstable carries 0.40.
    unstable.rerun
  ];
}
