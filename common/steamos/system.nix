# Builds a SteamOS machine's system-manager configuration without flakes. Each machine's default.nix
# calls this; rebuild.sh passes root's `nixos` and `system-manager` channels, which track the same
# release as the NixOS machines.
{
  nixpkgs,
  systemManager,
  system,
  modules,
}:
let
  pkgs = import nixpkgs { inherit system; };
in
(import "${systemManager}/nix/lib.nix" {
  inherit nixpkgs;
  # lib.nix takes the userborn flake. These machines keep SteamOS's accounts, and
  # system-manager's deactivation runs any userborn it finds on PATH, so an
  # empty package stands in.
  userborn.packages.${system}.default = pkgs.emptyDirectory;
}).makeSystemConfig
  { inherit modules; }
