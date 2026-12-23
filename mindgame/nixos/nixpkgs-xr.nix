_:
let
  nixpkgs-xr = import (import ../../lib/pins.nix).inputs.nixpkgs-xr;
in
{
  imports = [ nixpkgs-xr.nixosModules.nixpkgs-xr ];
}
