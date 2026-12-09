{ config, pkgs }:

(import ../../common-all/lib/import-dir.nix) ./. { inherit config pkgs; }
