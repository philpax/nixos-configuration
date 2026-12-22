# The upstreams pinned in ../pins:
#   pins = import ../lib/pins.nix;
let
  lock = builtins.fromJSON (builtins.readFile ../pins/flake.lock);
  locked = name: lock.nodes.${lock.nodes.root.inputs.${name}}.locked;

  flake-compat =
    let
      pin = locked "flake-compat";
    in
    import (
      builtins.fetchTarball {
        url = "https://github.com/${pin.owner}/${pin.repo}/archive/${pin.rev}.tar.gz";
        sha256 = pin.narHash;
      }
    );
in
rec {
  # Each pin as a flake input: its outputs if it is a flake, and its source tree as a path. The
  # source is fetched during evaluation, but only once something uses it.
  inputs = (flake-compat { src = ../pins; }).defaultNix.inputs;

  # A pin's source as a derivation, for one that only a build reads: evaluation does not fetch it.
  source =
    pkgs: name:
    let
      pin = locked name;
    in
    pkgs.fetchFromGitHub {
      inherit (pin) owner repo rev;
      hash = pin.narHash;
    };

  # The version of a package built from a branch: "unstable-" and the date of the commit.
  version =
    name:
    let
      date = inputs.${name}.lastModifiedDate;
      part = builtins.substring;
    in
    "unstable-${part 0 4 date}-${part 4 2 date}-${part 6 2 date}";
}
