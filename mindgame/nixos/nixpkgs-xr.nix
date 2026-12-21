_:
let
  nixpkgs-xr = import (
    builtins.fetchTarball "https://github.com/nix-community/nixpkgs-xr/archive/f72ffdfe1fb795b19e9f3051364ce1523cb879d4.tar.gz"
  );
in
{
  imports = [ nixpkgs-xr.nixosModules.nixpkgs-xr ];
}
