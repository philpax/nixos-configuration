{ config, pkgs }:

(import ../lib/import-dir.nix) ./. { inherit config pkgs; }
