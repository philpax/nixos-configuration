{ _class, pkgs, ... }:
let
  # Built from upstream's flake, tracking `mistress` HEAD; bump `rev` to update.
  makima =
    (builtins.getFlake "git+https://github.com/lun-4/makima?rev=3f1140f266f995414639ff5a0d2d71c42c14a63d")
    .packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = import ../../lib/modules.nix _class ./.;

  environment.systemPackages = [ makima ];
}
