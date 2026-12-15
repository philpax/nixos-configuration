# Guest-writable Samba shares for the local network.
{ config, lib, ... }:

let
  shares = config.philpax.samba.guestShares;
in
{
  options.philpax.samba.guestShares = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    example = {
      music = "/srv/music";
    };
    description = "Directories to share, by share name. Anyone on the network can read and write them.";
  };

  config = lib.mkIf (shares != { }) {
    services.samba = {
      enable = true;
      openFirewall = true;
      settings = {
        global = {
          workgroup = "WORKGROUP";
          "server string" = config.networking.hostName;
          "server role" = "standalone server";
          "map to guest" = "Bad User";
          "guest account" = "nobody";
          "security" = "user";
          "load printers" = "no";
          "printing" = "bsd";
          "printcap name" = "/dev/null";
        };
      }
      // lib.mapAttrs (name: path: {
        inherit path;
        comment = name;
        browsable = true;
        "read only" = false;
        "guest ok" = true;
        "create mask" = "0777";
        "directory mask" = "0777";
      }) shares;
    };
  };
}
