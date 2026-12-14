{ config, ... }:

let
  folders = import ../folders.nix;

  shares = [
    {
      name = "backup";
      path = folders.backup;
    }
    {
      name = "datasets";
      path = folders.datasets;
    }
    {
      name = "documents";
      path = folders.documents;
    }
    {
      name = "downloads";
      path = folders.downloads;
    }
    {
      name = "games";
      path = folders.games;
    }
    {
      name = "installers";
      path = folders.installers;
    }
    {
      name = "music_inbox";
      path = folders.music_inbox;
    }
    {
      name = "music";
      path = folders.music;
    }
    {
      name = "photos";
      path = folders.photos;
    }
    {
      name = "videos";
      path = folders.videos;
    }
    {
      name = "written";
      path = folders.written;
    }
  ];

  createShare = share: {
    ${share.name} = {
      inherit (share) path;
      comment = share.name;
      browsable = true;
      "read only" = false;
      "guest ok" = true;
      "create mask" = "0777";
      "directory mask" = "0777";
    };
  };

  shareConfigs = builtins.foldl' (acc: share: acc // (createShare share)) { } shares;
in
{
  services.samba = {
    enable = true;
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
    // shareConfigs;
  };

  networking.firewall.allowedTCPPorts = [
    139
    445
  ];
  networking.firewall.allowedUDPPorts = [
    137
    138
  ];
}
