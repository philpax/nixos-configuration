# Pinned nixpkgs-unstable, for packages whose stable-channel versions are too
# far behind. Import it with the host system and use the packages directly:
# `(import ../lib/nixpkgs-unstable.nix { system = pkgs.stdenv.hostPlatform.system; }).rerun`.
{ system }: import (import ./pins.nix).inputs.nixpkgs-unstable { inherit system; }
