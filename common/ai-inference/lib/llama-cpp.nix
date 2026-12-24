# A CUDA build of llama.cpp, or of a fork that kept its Nix packaging, from its flake input. It
# mirrors upstream's pkgsCuda instance (.devops/nix/nixpkgs-instances.nix) but builds only for
# `cudaCapabilities`, because every architecture upstream supports would take far longer.
{ flake, cudaCapabilities }:

let
  inherit (flake.inputs) nixpkgs;
  inherit (nixpkgs) lib;

  pkgsCuda = import nixpkgs {
    system = "x86_64-linux";
    config = {
      cudaSupport = true;
      inherit cudaCapabilities;
      cudaEnableForwardCompat = false;
      allowUnfreePredicate =
        p:
        builtins.all (
          license:
          license.free
          || builtins.elem license.shortName [
            "CUDA EULA"
            "cuDNN EULA"
          ]
        ) (p.meta.licenses or (lib.toList p.meta.license));
    };
  };
in
(pkgsCuda.callPackage "${flake}/.devops/nix/scope.nix" { llamaVersion = "0.0.0"; }).llama-cpp
