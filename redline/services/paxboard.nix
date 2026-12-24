{ pkgs, ... }:

let
  folders = import ../folders.nix;

  paxboardUser = "paxboard";
  paxboardGroup = "paxboard";
in
{
  users.users.${paxboardUser} = {
    isSystemUser = true;
    group = paxboardGroup;
    extraGroups = [ "editabledata" ];
    description = "paxboard service user";
    home = "/var/lib/paxboard";
    createHome = true;
    shell = "${pkgs.bash}/bin/bash";
  };

  users.groups.${paxboardGroup} = { };

  systemd.services.paxboard = {
    description = "paxboard";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];

    serviceConfig = {
      Type = "simple";
      User = paxboardUser;
      Group = paxboardGroup;

      Environment = [
        "NODE_ENV=development"
        "PATH=${pkgs.nodejs}/bin:/run/current-system/sw/bin"
      ];

      ExecStart = "${pkgs.nodejs}/bin/npm run dev";
      WorkingDirectory = folders.paxboard;
      ReadWritePaths = [
        folders.paxboard
      ];
      Restart = "always";
      RestartSec = "10";

      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = false; # Required for nvidia-smi access
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;

      LimitNOFILE = 65536;
      LimitNPROC = 1024;
    };
  };

  networking.firewall.allowedTCPPorts = [ 1729 ];

  # Board data lives on ssd0.
  redline.ssd0.services = [ "paxboard" ];
}
