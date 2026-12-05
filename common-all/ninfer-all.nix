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
  revision = "5701cd598dfebfca2c47f74c18fc8e9850a4ac33";
in
{
  inherit revision;

  # `nix-prefetch-url --unpack` of the GitHub tarball, converted to SRI.
  source = pkgs.fetchFromGitHub {
    owner = "iamwavecut";
    repo = "ninfer-all";
    rev = revision;
    hash = "sha256-ogJU9Gce6Tno7kTyl927gjJAo+rd9NH96Sd+bmO1m3I=";
  };

  # Commit-named image tags are immutable; the digests are the index digests
  # those tags resolved to when this pin was written. Redline uses the
  # CUDA 12.9 line because it is what that host already runs; the CUDA 13.4
  # digest is kept beside it so a Blackwell host can pin the same revision.
  images = {
    cuda12_9 = {
      ref = "ghcr.io/iamwavecut/ninfer-all";
      digest = "sha256:1b532960146ca99150c8ab2dcf453171a22f008fcf04c076776f7d0ee7fd8d5e";
    };
    cuda13_4 = {
      ref = "ghcr.io/iamwavecut/ninfer-all";
      digest = "sha256:e2ed26cdd92a352a7f3eeb7a2c1ae06764b8af9339c7ef7ca4743c6b06e7e4f8";
    };
  };

  # The published v3 artifact both hosts serve. Its vision tower requires
  # commit 7fcbbb13 or later, which this revision is.
  inkling2Mini = {
    modelId = "inkling-2-mini";
    artifact = "Inkling-2-Mini-UD-IQ4_XS-ninfer-v3.ninfer";
    sha256 = "a4a1bbfbdc1150cecc9df2bc12ae87c076330bff81579e243e7875115329bb54";
  };
}
