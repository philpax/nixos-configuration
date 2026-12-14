{
  config,
  lib,
  pkgs,
  ...
}:

(import ../../common-all/lib/import-dir.nix) ./. { inherit config lib pkgs; }
