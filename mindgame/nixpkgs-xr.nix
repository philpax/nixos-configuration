{ ... }:
let
  nixpkgs-xr = import (
    builtins.fetchTarball "https://github.com/nix-community/nixpkgs-xr/archive/a2e39a5ac290ffecb5c0761637b5ab9d5e7f4178.tar.gz"
  );
in
{
  imports = [ nixpkgs-xr.nixosModules.nixpkgs-xr ];
}
