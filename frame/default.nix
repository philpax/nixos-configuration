# Frame's system-manager configuration; rebuild.sh builds and activates it.
{
  nixpkgs ? <nixos>,
  systemManager ? <system-manager>,
}:
import ../common/steamos/system.nix {
  inherit nixpkgs systemManager;
  system = "aarch64-linux";
  modules = [ ./configuration.nix ];
}
