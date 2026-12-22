# ananke, and the llama.cpp/ik_llama.cpp CUDA packages it serves with.
# `ai.cudaCapabilities` has no default: every consumer must state which GPU
# architecture(s) to build for, since building every arch upstream supports
# drastically inflates compile time and there is no sane machine-independent
# default.
{
  config,
  lib,
  ...
}:

let
  inherit ((import ../../../lib/pins.nix).inputs) llama-cpp ik-llama-cpp;
  build =
    flake:
    import ../lib/llama-cpp.nix {
      inherit flake;
      inherit (config.ai) cudaCapabilities;
    };
in
{
  options.ai = {
    cudaCapabilities = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "CUDA architectures (nixpkgs cudaCapabilities format) to build ai.llamaCppCuda/ikLlamaCppCuda for. Required: no default, since it must match the machine's actual GPU.";
    };
    llamaCppCuda = lib.mkOption {
      type = lib.types.package;
      description = "CUDA-enabled llama-cpp package, built for ai.cudaCapabilities.";
      default = (build llama-cpp).overrideAttrs (old: {
        # Fixes a tensor split crash in meta backend shard registration.
        patches = (old.patches or [ ]) ++ [ ../lib/fattn-graph-reuse-fix.patch ];
      });
    };
    ikLlamaCppCuda = lib.mkOption {
      type = lib.types.package;
      # CPU kernels for IQ/KT/KS quants, and GLM DSA features that mainline lacked as of 2026-07.
      description = "CUDA-enabled ik_llama.cpp (ikawrakow fork) package, built for ai.cudaCapabilities.";
      default = build ik-llama-cpp;
    };
  };
}
