# Container images for `ai.containerImages`, as `{ name; tag; buildCommand; }`.
#
# An image built here is tagged with the hash of what it was built from, so an image and the config
# describing it cannot drift: change a pin and the tag changes, which is what `buildCommand` looks
# for when deciding whether to build. A pulled image must have a tag that upstream never moves, since
# one that is already present is not pulled again.
{ pkgs }:
let
  inherit (pkgs) lib;

  storeHash = path: lib.head (lib.splitString "-" (baseNameOf path));
in
{
  # A source tree carrying its own Dockerfile: `src` is both the build context and the recipe. Pin
  # it with a fetcher rather than pointing at a working tree, so the tag means something.
  mkSourceImage =
    {
      name,
      src,
      buildArgs ? { },
    }:
    let
      version =
        if buildArgs == { } then
          storeHash src
        else
          builtins.substring 0 32 (
            builtins.hashString "sha256" (
              builtins.toJSON {
                src = storeHash src;
                inherit buildArgs;
              }
            )
          );
      tag = "${name}:${version}";
    in
    {
      inherit name tag;
      buildCommand = ''
        if podman image exists ${tag}; then
          echo "image ${name}: ${tag} already built"
        else
          echo "image ${name}: building ${tag}"
          podman build --tag ${tag}${
            lib.concatStrings (
              lib.mapAttrsToList (arg: value: " --build-arg ${lib.escapeShellArg "${arg}=${value}"}") buildArgs
            )
          } ${src}
        fi
      '';
    };

  mkPulledImage =
    { name, tag }:
    {
      inherit name tag;
      buildCommand = ''
        if podman image exists ${tag}; then
          echo "image ${name}: ${tag} already present"
        else
          echo "image ${name}: pulling ${tag}"
          podman pull ${tag}
        fi
      '';
    };
}
