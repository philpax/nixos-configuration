# Runtime toolchain for the locally built Strata-family engines (strata, maya, xolotl).
#
# The engines are built in place from each source tree's `nix develop` shell, which locks its own
# nixpkgs. That shell is not a GC root, so its glibc, CUDA and libstdc++ can be collected out from under
# the binaries. The nixpkgs-strata pin makes the system closure own a set of them, and `wrap` runs an
# engine through the pinned loader so it never depends on its ELF interpreter or RUNPATH surviving.
#
# The pin must be at least as new as the nixpkgs in the engines' flake.lock: glibc, libstdc++ and CUDA
# 13.0 are backward compatible, so a newer one works and an older one does not.
{ pkgs }:

let
  pinned = import (import ../../../lib/pins.nix).inputs.nixpkgs-strata {
    system = "x86_64-linux";
    config.allowUnfree = true;
    config.cudaSupport = true;
  };
  cudaPackages = pinned.cudaPackages_13_0;
  inherit (pinned) glibc;
  libraryPath = pkgs.lib.concatStringsSep ":" [
    "${glibc}/lib"
    "${pinned.stdenv.cc.cc.lib}/lib"
    "${cudaPackages.backendStdenv.cc.cc.lib}/lib"
    "${cudaPackages.cudatoolkit}/lib"
    "/run/opengl-driver/lib"
  ];
in
{
  # A wrapper script that runs `exe` against the pinned libraries, ahead of whatever LD_LIBRARY_PATH the
  # caller set; the engine's own RUNPATH ($ORIGIN-relative libraries) is still searched after.
  #
  # By default the engine is exec'd directly, which requires its ELF interpreter to be the pinned glibc's
  # (referenced here, so the closure keeps it). `loader = true` runs it through the pinned ld.so instead,
  # for a binary whose interpreter is some other glibc; /proc/self/exe then names ld.so, which breaks
  # engines that locate files next to themselves (Strata's libstrata_kq.so loader does).
  wrap =
    {
      name,
      exe,
      loader ? false,
    }:
    pkgs.writeShellScript name (
      if loader then
        ''
          exec ${glibc}/lib/ld-linux-x86-64.so.2 --library-path ${libraryPath} ${exe} "$@"
        ''
      else
        ''
          export LD_LIBRARY_PATH=${libraryPath}
          exec ${exe} "$@"
        ''
    );
}
