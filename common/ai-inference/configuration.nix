{ _class, ... }:
{
  imports = import ../../lib/modules.nix _class ./.;
}
