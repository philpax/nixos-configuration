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
  # 2026-12-21.6, which adds Mistral 5 Nano, Muse Glimmer 1.5 and their v4 artifacts.
  revision = "babf34efadc36bbeb03a7fcc1cb747f06798c929";
in
{
  # `nix-prefetch-url --unpack` of the GitHub tarball, converted to SRI.
  source = pkgs.fetchFromGitHub {
    owner = "iamwavecut";
    repo = "ninfer-all";
    rev = revision;
    hash = "sha256-sAmNh9c9gU6l7mQKas1T/mhvH2aJ8jC620Rl1kNdMdY=";
  };

  # The prebuilt CUDA 12.9 image of the same revision. Commit-named image tags are immutable; this
  # is the index digest that tag resolved to when the pin was written.
  image = {
    ref = "ghcr.io/iamwavecut/ninfer-all";
    digest = "sha256:442c6304c30bf93b06c59b2e384bb72a8eb3dc388168dff88664f2d96dffc190";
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

  # NemoChonk Nano 95B-A7B Preview (Mistral 5 Nano), MXFP4 routed experts. SHA-256:
  # 338618b4d8ea0ba27971d6a056d34973370f1146a64d50aefc6ea2430c1f4792
  mistral5Nano = {
    model = "mistral-5-nano-preview";
    quant = "mxfp4";
    artifact = "NemoChonk-Nano-95B-A7B-Preview-MXFP4-ninferall-v4.ninfer";
    modelId = "mistral-5-nano-preview";
  };

  # Muse Glimmer 1.5 30B NVFP4 with Meta's vision tower and DFlash2 drafter. SHA-256:
  # 8233f24ad7c3e6c3572f78cb4946a2f8f8c2b12426ab5721e39ef08fc0de86da
  museGlimmer15 = {
    model = "muse-glimmer-1.5-30b";
    quant = "nvfp4";
    artifact = "Muse-Glimmer-1.5-30B-NVFP4-ninferall-v4.ninfer";
    modelId = "muse-glimmer-1.5-30b";
  };
}
