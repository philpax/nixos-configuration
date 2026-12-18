{ _class, pkgs, ... }:
let
  # Built from upstream's flake, tracking `mistress` HEAD; bump `rev` to update.
  makima =
    (builtins.getFlake "git+https://github.com/lun-4/makima?rev=c0440209ff6797e5c30e740341eb9daef90b798a")
    .packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = import ../../lib/modules.nix _class ./.;

  environment.systemPackages = [ makima ];
}
