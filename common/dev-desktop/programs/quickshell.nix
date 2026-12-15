{
  config,
  lib,
  pkgs,
  ...
}:

let
  # imiric/qml-niri: a QML plugin exposing niri's IPC (workspaces, focused window, events), which
  # nixpkgs does not package.
  qml-niri-rev = "4b31c331eccd9c99a7d97c778e374672b4a39c29";
  qml-niri-src = builtins.fetchTarball {
    url = "https://github.com/imiric/qml-niri/archive/${qml-niri-rev}.tar.gz";
    sha256 = "sha256-c3bZ2cfMBMkxuADzkZn0jJJsgDXan4p43wBSAju1n0g=";
  };
  qml-niri = pkgs.callPackage (qml-niri-src + "/default.nix") {
    version = "main-${builtins.substring 0 7 qml-niri-rev}";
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
