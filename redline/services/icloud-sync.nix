{ pkgs, ... }:

let
  folders = import ../folders.nix;

  icloudDir = folders.photos_icloud;
  username = "me@philpax.me";
  serviceUser = "icloudpd";
  serviceGroup = "icloudpd";

  icloudSyncScript = pkgs.writeShellScript "icloud-sync" ''
    set -euo pipefail

    echo "Starting iCloud sync process"

    if ! mkdir -p "${icloudDir}"; then
        echo "ERROR: Failed to create iCloud directory ${icloudDir}"
        exit 1
    fi

    echo "Running icloudpd sync..."
    if ! ${pkgs.icloudpd}/bin/icloudpd \
        --directory "${icloudDir}" \
        --username "${username}"; then
        echo "ERROR: icloudpd sync failed"
        exit 1
    fi

    echo "iCloud sync completed successfully"
  '';

in
{
  users.users.${serviceUser} = {
    isSystemUser = true;
    group = serviceGroup;
    extraGroups = [ "editabledata" ];
    home = "/var/lib/${serviceUser}";
    createHome = true;
  };

  users.groups.${serviceGroup} = { };

  systemd.services.icloud-sync = {
    description = "iCloud Photo Sync Service";
    after = [ "multi-user.target" ];

    # icloudDir lives on ssd0, and ProtectSystem=strict + ReadWritePaths makes systemd
    # build the mount namespace BEFORE ExecStart — so if ssd0 is not mounted yet the
    # unit dies with 226/NAMESPACE and the script's own `mkdir -p` never gets a chance
    # to run. RequiresMountsFor makes systemd derive the right mount unit from the path
    # and both order against it and pull it in. Without this the unit fails on every
    # boot where the Persistent= catch-up run wins the race against mnt-ssd0.mount,
    # which is how it failed during the 2026-08-01 ssd0 rebuild.
    unitConfig.RequiresMountsFor = icloudDir;

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${icloudSyncScript}";
      User = serviceUser;
      Group = serviceGroup;

      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [
        icloudDir
        "/var/lib/${serviceUser}"
      ];
      ProtectHome = false;
      NoNewPrivileges = true;

      # Timeout after 2 hours (iCloud sync can take a while)
      TimeoutStartSec = "2h";

      StandardOutput = "journal";
      StandardError = "journal";
    };
  };

  systemd.timers.icloud-sync = {
    description = "Daily iCloud Photo Sync Timer";
    wantedBy = [ "timers.target" ];

    timerConfig = {
      OnCalendar = "daily";
      # If the system was off, run as soon as possible
      Persistent = true;
      # Add some randomization to avoid issues if multiple systems run this
      RandomizedDelaySec = "30m";
    };

    unitConfig = {
      Requires = "icloud-sync.service";
    };
  };

  # The photo sync target lives on ssd0.
  redline.ssd0 = {
    services = [ "icloud-sync" ];
    timers = [ "icloud-sync" ];
  };

  redline.manualJobs.icloud-sync.title = "iCloud Sync";

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "icloud-auth" ''
      if [ "$(id -u)" -ne 0 ]; then
          echo "This command requires root privileges. Use: sudo icloud-auth"
          exit 1
      fi

      echo "Starting iCloud authentication for ${pkgs.icloudpd}/bin/icloudpd..."
      echo "You will be prompted for your password and 2FA code."
      echo

      sudo -u ${serviceUser} ${pkgs.icloudpd}/bin/icloudpd \
        --username "${username}" \
        --directory "${icloudDir}" \
        --auth-only

      echo
      echo "Authentication complete. You can now run icloud-sync to start syncing."
    '')
  ];
}
