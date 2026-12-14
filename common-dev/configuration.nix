# Shared dev layer entry point: programs and services (auto-imported
# directories). Machines import this file; Frame imports portable.nix
# directly instead.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    (import ./programs { inherit config lib pkgs; })
    (import ./services { inherit config lib pkgs; })
  ];
}
