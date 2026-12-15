{ config, pkgs, ... }:

let
  folders = import ../folders.nix;
  resticSecrets = import ../secrets/restic.nix;

  backupMappings = [
    # Primary SSD -> secondary SSD (local backup)
    {
      src = folders.music;
      dst = "${folders.backups.data}/music";
    }
    {
      src = folders.written;
      dst = "${folders.backups.data}/written";
    }
    # Primary SSD -> ZFS pool (local backup)
    {
      src = folders.photos;
      dst = folders.storageBackup.photos;
    }
    {
      src = folders.music;
      dst = folders.storageBackup.music;
    }
    {
      src = folders.written;
      dst = folders.storageBackup.written;
    }
    {
      src = folders.notes;
      dst = folders.storageBackup.notes;
    }
    # Primary SSD -> ZFS backup pool (also picked up by restic -> external)
    {
      src = folders.minecraft;
      dst = "${folders.backup}/Minecraft Servers/2026-05-create";
    }
    # Back up the workspace and its generated data, including records that
    # cannot be reproduced. The repository has no remote.
    {
      src = folders.ai.workspace;
      dst = "${folders.backup}/vertas-train";
    }
    # The workspace links into this archive with absolute symlinks, which rsync
    # copies as links, so the archive needs its own mapping.
    {
      src = folders.ai.workspaceArchive;
      dst = "${folders.backup}/vertas-train-archive";
    }
    # Primary SSD -> external drive (offsite backup)
    {
      src = folders.photos;
      dst = "${folders.backups.external}/Photos";
    }
    {
      src = folders.music;
      dst = "${folders.backups.external}/Music";
    }
    {
      src = folders.written;
      dst = "${folders.backups.external}/Written";
    }
    # ZFS pool -> external drive (offsite backup)
    # `excludes` are rsync --exclude patterns, relative to the source root.
    {
      src = folders.downloads;
      dst = "${folders.backups.external}/Downloads";
    }
    {
      src = folders.documents;
      dst = "${folders.backups.external}/Documents";
    }
    {
      src = folders.games;
      dst = "${folders.backups.external}/Games";
      # Re-downloadable from Steam / the MSFS store
      excludes = [
        "/Steam/"
        "/Flight Simulator/"
      ];
    }
    {
      src = folders.videos;
      dst = "${folders.backups.external}/Videos";
      # Re-obtainable media; the external drive is for irreplaceable data
      excludes = [
        "/Movies/"
        "/TV Shows/"
      ];
    }
    # TODO: consider backing up: others (immich, datasets, installers)
  ];

  # Serialise each mapping as src|dst|exclude,exclude,... for the shell loop
  serialiseMapping = m: "${m.src}|${m.dst}|${builtins.concatStringsSep "," (m.excludes or [ ])}";

  backupScript = pkgs.writeShellScript "backup-sync" ''
    set -euo pipefail

    LOCK_FILE="/var/run/backup-sync.lock"
    USER_TO_NOTIFY="${config.mainUser}"

    notify_error() {
        local error_msg="$1"
        echo "ERROR: $error_msg"

        if command -v wall >/dev/null; then
            echo "Backup sync failed: $error_msg" | wall
        fi

        if who | grep -q "$USER_TO_NOTIFY" && command -v write >/dev/null; then
            echo "Backup sync failed: $error_msg" | write "$USER_TO_NOTIFY" || true
        fi

        if command -v systemd-cat >/dev/null; then
            echo "Backup sync failed: $error_msg" | systemd-cat -t backup-sync -p err
        fi

        exit 1
    }

    if [ -f "$LOCK_FILE" ]; then
        notify_error "Another backup process is already running (lock file exists)"
    fi

    echo $$ > "$LOCK_FILE"
    trap 'rm -f "$LOCK_FILE"' EXIT

    echo "Starting backup sync process"

    if [ ! -d "${folders.backups.external}" ]; then
        notify_error "External backup directory ${folders.backups.external} not found or not mounted"
    fi

    declare -a mappings=(
      ${builtins.concatStringsSep "\n      " (map (m: ''"${serialiseMapping m}"'') backupMappings)}
    )

    total_mappings=''${#mappings[@]}
    current_mapping=0
    failed_mappings=()

    for mapping in "''${mappings[@]}"; do
        current_mapping=$((current_mapping + 1))
        IFS='|' read -r src dst excludes <<< "$mapping"

        declare -a exclude_args=()
        if [ -n "$excludes" ]; then
            IFS=',' read -r -a exclude_patterns <<< "$excludes"
            for pattern in "''${exclude_patterns[@]}"; do
                exclude_args+=(--exclude "$pattern")
            done
        fi

        echo "[$current_mapping/$total_mappings] Syncing: $src -> $dst''${excludes:+ (excluding: $excludes)}"

        if [ ! -d "$src" ]; then
            echo "WARNING: Source directory $src does not exist, skipping"
            continue
        fi

        if ! mkdir -p "$dst"; then
            echo "ERROR: Failed to create destination directory $dst"
            failed_mappings+=("$src -> $dst (mkdir failed)")
            continue
        fi

        echo "  Counting files..."
        file_count=$(find "$src" -type f 2>/dev/null | wc -l)
        echo "  Found approximately $file_count files to sync"

        # Calculate progress interval (every 10% or minimum every 1000 files)
        progress_interval=$((file_count / 10))
        if [ "$progress_interval" -lt 1000 ]; then
            progress_interval=1000
        fi

        # Perform rsync with periodic progress updates (no deletion)
        if ! ${pkgs.rsync}/bin/rsync \
            --archive \
            --human-readable \
            --partial \
            --partial-dir=.rsync-partial \
            --stats \
            --out-format="PROGRESS: %i %n" \
            "''${exclude_args[@]}" \
            "$src/" "$dst/" | \
            ${pkgs.gawk}/bin/awk -v interval="$progress_interval" '
            BEGIN { count = 0; last_report = 0 }
            /^PROGRESS:/ {
                count++;
                if (count - last_report >= interval) {
                    printf "  Progress: %d files processed...\n", count
                    last_report = count
                }
            }
            !/^PROGRESS:/ { print }
            '; then

            echo "ERROR: rsync failed for $src -> $dst"
            failed_mappings+=("$src -> $dst (rsync failed)")
            continue
        fi

        echo "[$current_mapping/$total_mappings] Completed: $src -> $dst"
    done

    if [ ''${#failed_mappings[@]} -eq 0 ]; then
        echo "Backup sync completed successfully for all $total_mappings mappings"

        if who | grep -q "$USER_TO_NOTIFY" && command -v write >/dev/null; then
            echo "Backup sync completed successfully at $(date)" | write "$USER_TO_NOTIFY" || true
        fi
    else
        error_summary="Backup sync completed with ''${#failed_mappings[@]} failures:"
        for failed in "''${failed_mappings[@]}"; do
            error_summary="$error_summary\n  - $failed"
        done
        notify_error "$error_summary"
    fi

    echo "Backup sync process finished"
  '';

in
{
  systemd.services.backup-sync = {
    description = "Backup Sync Service";
    after = [ "multi-user.target" ];

    serviceConfig = {
      ExecStart = "${backupScript}";
      ExecStopPost = "-${pkgs.coreutils}/bin/rm -f /var/run/backup-sync.lock";
      User = "root";
      Group = "root";

      # Security settings
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [
        folders.backups.external
        folders.backups.data
        folders.mounts.ssd0
        folders.mounts.storage
        "/var/run"
        "/dev/pts" # For write command
      ];
      ProtectHome = true;
      NoNewPrivileges = true;

      # No timeout - backups can take a very long time
      TimeoutStartSec = "infinity";

      # Logging
      StandardOutput = "journal";
      StandardError = "journal";
    };
  };

  systemd.timers.backup-sync = {
    description = "Weekly Backup Sync Timer";
    wantedBy = [ "timers.target" ];

    timerConfig = {
      # Run every Sunday at 2 AM
      OnCalendar = "Sun *-*-* 02:00:00";
      # Do not run if the system was off
      Persistent = false;
      # Add some randomization to avoid issues if multiple systems run this
      RandomizedDelaySec = "30m";
    };
  };

  # backup-sync reads ssd0 as its source: running it against a missing source would
  # do nothing useful, and its rsync has no --delete so it cannot damage the
  # destination, but there is no reason to let it fire.
  redline.ssd0 = {
    services = [ "backup-sync" ];
    timers = [ "backup-sync" ];
  };

  redline.unitAlerts.units = [ "backup-sync" ];

  redline.manualJobs.backup-sync.title = "Backup Sync";

  environment.systemPackages = [
    pkgs.fuse # For restic mount
  ];

  # Only need to ensure run directory exists for lock file
  systemd.tmpfiles.rules = [
    "d /var/run 0755 root root -"
  ];

  # Restic backup for storage/backup -> external drive
  services.restic.backups.external = {
    paths = [ folders.backup ];
    repository = "${folders.backups.external}/Backup";
    passwordFile = toString (pkgs.writeText "restic-pw" resticSecrets.password);
    initialize = true;

    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };

    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 12"
      "--keep-yearly 5"
    ];
  };
}
