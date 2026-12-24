{ _class, pkgs, ... }:
let
  pins = import ../../lib/pins.nix;
  makima = pins.inputs.makima.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = import ../../lib/modules.nix _class ./.;

  environment.systemPackages = [ makima ];
}
