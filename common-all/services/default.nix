{
  config,
  lib,
  pkgs,
  ...
}:

(import ../lib/import-dir.nix) ./. { inherit config lib pkgs; }
