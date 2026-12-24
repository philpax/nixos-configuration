{ pkgs }:
with pkgs;
[
  rustup
  go
  gcc
  python3
  python3Packages.pip
  poetry
  nodejs_latest
  pnpm
  uv
  stylua
  python3Packages.huggingface-hub
  python3Packages.hf-xet # Xet-accelerated `hf download` for large model pulls

  gnumake
  cmake
  gh
  (import ../../../lib/pins.nix).inputs.ttt.packages.${stdenv.hostPlatform.system}.default

  openssl
  openssl.dev
  pkg-config
  clang
  lld
  libgcc
]
