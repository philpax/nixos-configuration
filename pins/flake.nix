{
  # Every upstream repository this configuration pins. Each input names the branch it follows, or
  # none for the default branch; flake.lock holds the commit. An input that names a release asset
  # follows the latest release. Modules read them through ../lib/pins.nix, and ../update-flakes.py
  # moves them.
  description = "Pinned upstreams";

  inputs = {
    # Flakes whose outputs are used. The Noctalia family's cachix branches hold the newest commits
    # that its binary cache has.
    ananke.url = "github:philpax/ananke";
    blackbird.url = "github:philpax/blackbird";
    cozette.url = "github:the-moonwitch/Cozette/main";
    ik-llama-cpp.url = "github:ikawrakow/ik_llama.cpp";
    llama-cpp.url = "github:ggml-org/llama.cpp";
    luciole.url = "github:noctalia-dev/luciole/cachix";
    noctalia.url = "github:noctalia-dev/noctalia/cachix";
    noctalia-greeter.url = "github:noctalia-dev/noctalia-greeter/cachix";
    umbriel.url = "github:noctalia-dev/umbriel/cachix";
    makima.url = "github:lun-4/makima";
    moonshine.url = "github:hgaiser/moonshine";
    nix-vrft.url = "github:Naraenda/nix-vrft";
    nixos-note8.url = "github:philpax/nixos-note8";
    paseo.url = "github:getpaseo/paseo";
    ttt.url = "github:eugenioenko/ttt";

    # Source trees.
    alsa-ucm-conf = {
      url = "github:alsa-project/alsa-ucm-conf";
      flake = false;
    };
    basalt = {
      url = "github:jesdga95/basalt";
      flake = false;
    };
    cfx-server-data = {
      url = "github:citizenfx/cfx-server-data";
      flake = false;
    };
    flake-compat = {
      url = "github:edolstra/flake-compat";
      flake = false;
    };
    ninfer-all = {
      url = "github:iamwavecut/ninfer-all";
      flake = false;
    };
    nixpkgs-strata = {
      url = "github:NixOS/nixpkgs/nixos-unstable";
      flake = false;
    };
    nixpkgs-unstable = {
      url = "github:NixOS/nixpkgs/nixpkgs-unstable";
      flake = false;
    };
    nixpkgs-xr = {
      url = "github:nix-community/nixpkgs-xr";
      flake = false;
    };
    redlib = {
      url = "github:Nachtalb/redlib";
      flake = false;
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      flake = false;
    };
    vmenu = {
      url = "https://github.com/TomGrobbe/vMenu/releases/download/enhanced-v1.0.23/vMenu-Enhanced-Legacy-v1.0.23.zip";
      flake = false;
    };
  };

  outputs = _: { };
}
