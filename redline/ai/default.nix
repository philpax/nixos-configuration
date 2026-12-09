# Both GPUs are RTX 3090s (sm_86).
{ ... }:
let
  cudaCapabilities = [ "8.6" ];
in
{
  imports = [
    ./users.nix
    ./ananke.nix
  ];

  config = {
    ai.cudaCapabilities = cudaCapabilities;
    # nixpkgs builds its own CUDA-enabled packages for the same GPUs.
    nixpkgs.config.cudaCapabilities = cudaCapabilities;
  };
}
