# Import every .nix file in a directory (except default.nix) as modules.
# moduleArgs are passed through to each file unchanged.
dir: moduleArgs: {
  imports = builtins.map (name: import (dir + "/${name}") moduleArgs)
    (
      builtins.filter (name: name != "default.nix" && builtins.match ".*\\.nix$" name != null)
      (builtins.attrNames (builtins.readDir dir))
    );
}
