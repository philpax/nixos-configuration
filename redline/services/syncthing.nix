{ config, lib, ... }:

let
  folders = import ../folders.nix;
  topology = import ../../common/all/services/syncthing/topology.nix;
  gamesDir = "${folders.installers}/Games";
  gameFolder = name: {
    path = "${gamesDir}/${name}";
    devices = [ "aynthor" ];
    ignorePerms = true;
    versioning = {
      type = "simple";
      params.keep = "5";
    };
  };
  # Not synced: ps3, windows, x360
  gameFolders = lib.genAttrs [
    "dreamcast"
    "gba"
    "gc"
    "n3ds"
    "n64"
    "nds"
    "ps2"
    "psp"
    "psvita"
    "psx"
    "saturn"
    "snes"
    "switch"
    "wii"
    "wiiu"
  ] gameFolder;
in
{
  users.users.syncthing = {
    isSystemUser = true;
    group = "syncthing";
    extraGroups = [ "editabledata" ];
    home = "/var/lib/syncthing";
    createHome = true;
  };
  users.groups.syncthing = { };

  # Main comes from the shared topology, and lives on ssd0; the game folders are local.
  philpax.syncthing.device = lib.mkIf config.redline.ssd0.enable "redline";
  philpax.syncthing.folderPaths.Main = folders.notes;
  redline.ssd0.services = lib.optional config.redline.ssd0.enable "syncthing";
  services.syncthing = {
    user = "syncthing";
    group = "syncthing";
    dataDir = "/var/lib/syncthing";
    configDir = "/var/lib/syncthing/.config/syncthing";
    settings = {
      devices.aynthor.id = topology.devices.aynthor;
      folders = {
        Main.ignorePerms = true;
      }
      // gameFolders
      // {
        "saves" = gameFolder "Saves";
      };
    };
  };
}
