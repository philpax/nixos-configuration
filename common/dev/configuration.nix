{ _class, pkgs, ... }:
{
  imports = import ../../lib/modules.nix _class ./.;

  environment.systemPackages = import ./packages/development.nix { inherit pkgs; };
}
