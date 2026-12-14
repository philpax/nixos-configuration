# The iamwavecut/ninfer-all line, shared by both machines.
#
# It carries the `gguf_blocks_v1` loader the GGUF-repackaged artifacts (Swift
# GSQ-RCO and Inkling 2 Mini) need; upstream ninfer cannot load those. The
# Ryan-gsq fork the Swift card names also can, but predates the fix for
# creating its cuBLAS handle under graph capture, so wide verify graphs fail
# at startup there.
#
# One revision for both hosts: mindgame builds it from source for sm_120a,
# redline pulls the prebuilt CUDA 12.9 multiarch image (which includes
# sm_86).
{ pkgs }:

let
  revision = "3596b2dd34e919093f7d8d3613ffae26c6207c22";
in
{
  # `nix-prefetch-url --unpack` of the GitHub tarball, converted to SRI.
  source = pkgs.fetchFromGitHub {
    owner = "iamwavecut";
    repo = "ninfer-all";
    rev = revision;
    hash = "sha256-sLhZlQN/nNeremPVfMiWYXD3t6UW3iYyfD3Q7IA7C54=";
  };

  # The prebuilt CUDA 12.9 image of the same revision. Commit-named image tags are immutable; this
  # is the index digest that tag resolved to when the pin was written.
  image = {
    ref = "ghcr.io/iamwavecut/ninfer-all";
    digest = "sha256:366b7f41a71dfec584a68e3eab564122bc6ef9f66ccbb103d3028374ba6b67f9";
  };

  # The published v3 artifact both hosts serve. Its vision tower requires commit 7fcbbb13 or later,
  # which this revision is. SHA-256 of the file:
  # a4a1bbfbdc1150cecc9df2bc12ae87c076330bff81579e243e7875115329bb54
  inkling2Mini = {
    model = "inkling-2-mini";
    quant = "iq4xs";
    artifact = "Inkling-2-Mini-UD-IQ4_XS-ninfer-v3.ninfer";
    modelId = "inkling-2-mini";
  };
}
