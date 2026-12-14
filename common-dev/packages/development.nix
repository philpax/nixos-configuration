{ pkgs }:
let
  # Built from upstream's flake, tracking `mistress` HEAD; bump `rev` to update.
  makima =
    (builtins.getFlake "git+https://github.com/lun-4/makima?rev=3f1140f266f995414639ff5a0d2d71c42c14a63d")
    .packages.${pkgs.stdenv.hostPlatform.system}.default;
in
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
  (pkgs.callPackage ./ttt.nix { })
  makima

  openssl
  openssl.dev
  pkg-config
  clang
  lld
  libgcc
]
