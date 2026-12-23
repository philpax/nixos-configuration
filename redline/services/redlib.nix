{
  pkgs,
  ...
}:

let
  pins = import ../../lib/pins.nix;
  src = pins.inputs.redlib;
  cargoToml = builtins.fromTOML (builtins.readFile "${src}/Cargo.toml");

  # The fork requires a newer Rust than nixpkgs has; keep its toolchain local to this package.
  rustPkgs = pkgs.extend (import pins.inputs.rust-overlay);
  rustToolchain = rustPkgs.rust-bin.stable."${cargoToml.package.rust-version}.0".minimal;
  redlibRustPlatform = pkgs.makeRustPlatform {
    rustc = rustToolchain;
    cargo = rustToolchain;
  };
  redlib-unstable =
    (pkgs.redlib.override {
      rustPlatform = redlibRustPlatform;
    }).overrideAttrs
      (oldAttrs: {
        version = "${cargoToml.package.version}-${pins.version "redlib"}";
        inherit src;
        env = (oldAttrs.env or { }) // {
          GIT_HASH = src.rev;
        };
        cargoDeps = redlibRustPlatform.importCargoLock { lockFile = "${src}/Cargo.lock"; };
        # BoringSSL (via btls-sys) needs cmake, go, git, perl, and libclang for bindgen.
        nativeBuildInputs =
          (oldAttrs.nativeBuildInputs or [ ])
          ++ (with pkgs; [
            cmake
            go
            perl
            git
            pkg-config
          ])
          ++ [ redlibRustPlatform.bindgenHook ];
        # zstd-sys is built with ZSTD_SYS_USE_PKG_CONFIG=1 by the cargo setup hook.
        buildInputs = (oldAttrs.buildInputs or [ ]) ++ [ pkgs.zstd ];
        checkFlags = (oldAttrs.checkFlags or [ ]) ++ [
          "--skip=oauth::tests::test_generic_web_backend"
          "--skip=oauth::tests::test_mobile_spoof_backend"
          "--skip=backends::live_tests::"
        ];
      });
in
{
  services.redlib = {
    enable = true;
    openFirewall = true;
    package = redlib-unstable;
    port = 10000;
    settings = {
      REDLIB_SFW_ONLY = "off";
      REDLIB_BANNER = "philpax's personal redlib. you probably shouldn't have access to this, unless you're me.";
      REDLIB_ROBOTS_DISABLE_INDEXING = "on";
      REDLIB_DEFAULT_FRONT_PAGE = "default";
      REDLIB_DEFAULT_LAYOUT = "compact";
      REDLIB_DEFAULT_WIDE = "off";
      REDLIB_DEFAULT_BLUR_SPOILER = "on";
      REDLIB_DEFAULT_BLUR_NSFW = "on";
      REDLIB_DEFAULT_SUBSCRIPTIONS = builtins.concatStringsSep "+" [
        "datahoarder"
        "fujifilm"
        "LocalLLaMA"
        "hardware"
        "rust"
        "selfhosted"
        "StableDiffusion"
        "steinsgate"
      ];
      REDLIB_DEFAULT_REMOVE_DEFAULT_FEEDS = "on";
    };
  };
}
