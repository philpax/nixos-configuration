{
  config,
  lib,
  pkgs,
  ...
}:

let
  # imiric/qml-niri: a QML plugin exposing niri's IPC (workspaces, focused window, events), which
  # nixpkgs does not package.
  qml-niri-src = (import ../../../lib/pins.nix).inputs.qml-niri;
  qml-niri = pkgs.callPackage (qml-niri-src + "/default.nix") {
    version = "main-${qml-niri-src.shortRev}";
  };
in
{
  options.philpax.quickshell.package = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    # As in qml-niri's flake: Qt's wrapper puts the plugins in buildInputs on QML2_IMPORT_PATH.
    default = pkgs.quickshell.overrideAttrs (prev: {
      buildInputs = [ qml-niri ] ++ prev.buildInputs;
    });
    description = "Quickshell with the niri IPC plugin, as the panels need it.";
  };

  config.environment.systemPackages = [ config.philpax.quickshell.package ];
}
