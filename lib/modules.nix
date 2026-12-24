# The modules a layer or machine owns: each .nix file directly in its programs/ and services/, and
# in its nixos/ when NixOS is evaluating it. NixOS evaluates modules of class "nixos";
# system-manager, which the SteamOS machines use, sets no class.
#
#   { _class, ... }: { imports = import ../lib/modules.nix _class ./.; }
class: directory:
let
  modulesIn =
    name:
    let
      path = directory + "/${name}";
    in
    if builtins.pathExists path then
      map (file: path + "/${file}") (
        builtins.filter (file: builtins.match ".*\\.nix" file != null) (
          builtins.attrNames (builtins.readDir path)
        )
      )
    else
      [ ];
in
builtins.concatMap modulesIn (
  [
    "programs"
    "services"
  ]
  ++ (if class == "nixos" then [ "nixos" ] else [ ])
)
