# Global kill switch for /mnt/ssd0 and everything downstream of it.
#
# Set `redline.ssd0.enable = false;` and rebuild to bring the machine up with the
# drive completely untouched: not mounted, no swap on it, no service holding it open.
# That makes it safe to unmount, fsck, mkfs or physically pull.
#
# Why this exists: on 2026-08-01 the btrfs filesystem on nvme1n1p1 forced itself
# read-only mid-session (silent lost writes from an NVMe controller fault). Tearing it
# down by hand meant chasing fifteen services, a bind mount and a live swapfile, and
# `swapoff` then failed with EROFS because the filesystem was already read-only — the
# swapfile pins the mount, so the drive could not be released without a reboot.
# Flipping a flag and rebooting avoids all of that.
#
# Deliberately blunt: it disables whole services rather than selectively removing
# ssd0 paths from them. `samba` in particular also serves /storage shares, and those
# go down too. That is the right trade for a maintenance switch — predictable beats
# clever when you are about to erase a disk.
#
# The units that touch the drive declare themselves in `redline.ssd0.services` and
# `redline.ssd0.timers` next to their definitions; this module owns the drive and
# flips everything registered here off.
#
# While the switch is on, registered services also wait for the drive, and do not start
# without it: one that starts anyway writes to the root filesystem under the bare
# mountpoint, or reports success having done nothing.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.redline.ssd0;
  off = lib.mkForce false;
  folders = import ../folders.nix;
  unitsLib = import ../lib/units.nix;
  mountUnit = "${utils.escapeSystemdPath folders.mounts.ssd0}.mount";
in
{
  options.redline.ssd0 = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether /mnt/ssd0 is mounted and its dependent services run.

        When false: the filesystem and the /var/lib/immich bind mount are not mounted,
        no swapfile is activated on it, btrfs autoScrub skips it, and every unit
        registered in `services` and `timers` below is disabled. Intended for
        maintenance on the drive itself.
      '';
    };

    services = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Units that read or write /mnt/ssd0, declared by the modules that own them.
        They only start once the drive is mounted, and are disabled along with it
        when `enable` is false.
      '';
    };

    timers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Timers of the units in `services`, likewise disabled with the drive.";
    };

    tmpfiles = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        tmpfiles.d rules for paths on /mnt/ssd0, applied once it is mounted.
        `systemd.tmpfiles.rules` does not wait for the drive, so it can create them
        under the bare mountpoint instead.
      '';
    };
  };

  config = {
    # nofail on both mounts (the bind fails whenever ssd0 does): if the device
    # doesn't probe — as on the 2026-08-05 cold boot — the box must come up with
    # ssd0's services down rather than drop to an emergency shell, which on a
    # headless machine means walking to it.
    fileSystems = lib.mkIf cfg.enable {
      ${folders.mounts.ssd0} = {
        device = "/dev/disk/by-uuid/68847514-728b-451c-8145-b2eaa1871e8d";
        fsType = "btrfs";
        options = [
          "compress=zstd"
          "noatime"
          "discard=async"
          "nofail"
          "x-systemd.device-timeout=30s"
        ];
      };

      # The bind's source lives inside ssd0, so it must be absent together with
      # the mount: a bind left behind pins the filesystem and blocks unmounting it.
      "/var/lib/immich" = {
        device = folders.immich;
        fsType = "none";
        options = [
          "bind"
          "nofail"
        ];
      };
    };

    # Swap lives on ssd0, so it goes away with it. This is not optional tidiness: an
    # active swapfile pins the filesystem, and `swapoff` on an already-read-only btrfs
    # fails with EROFS — which is exactly how the 2026-08-01 teardown got stuck.
    swapDevices = lib.optionals cfg.enable [
      {
        device = "${folders.mounts.ssd0}/swapfile";
        size = 64 * 1024; # 64 GB
      }
    ];

    # Auto-scrub btrfs weekly.
    #
    # This works — it caught the 2026-08-01 corruption a full week early, on Jul 27
    # (`Error summary: csum=9`, unit exited 3 and went to `failed`). Nobody was told,
    # so the warning was lost. The detection was never the problem; the alerting was.
    # That gap is now covered by services/unit-alerts.nix, which hooks OnFailure= on
    # this unit and shows any failed unit at login.
    services.btrfs.autoScrub = {
      inherit (cfg) enable;
      interval = "weekly";
      fileSystems = lib.optionals cfg.enable [ folders.mounts.ssd0 ];
    };

    # Only root may create or rename entries at the top of the drive. Root processes follow paths
    # there (backup-sync, the Immich bind mount, and the rules below), so anyone who could plant a
    # symlink in their place could have root act on another file. systemd-tmpfiles refuses to work
    # under a directory that someone else could change in this way. Inside, the directories keep
    # their own owners and modes.
    redline.ssd0.tmpfiles = [ "z ${folders.mounts.ssd0} 0755 root root -" ];

    # nixpkgs' template, which it instantiates for each scrubbed filesystem. It only exists when the
    # drive does.
    redline.unitAlerts.units = lib.optionals cfg.enable [
      "btrfs-scrub@"
      "ssd0-ready"
    ];

    # Registering a name nothing defines would leave the real unit running on the drive.
    assertions =
      map (unit: {
        assertion = unitsLib.isDefined config.systemd.services unit;
        message = "redline.ssd0.services: nothing defines ${unit}.service";
      }) cfg.services
      ++ map (unit: {
        assertion = config.systemd.timers ? ${unit} && config.systemd.timers.${unit}.timerConfig != { };
        message = "redline.ssd0.timers: nothing defines ${unit}.timer";
      }) cfg.timers;

    # restic (services.restic.backups.external) is intentionally left alone: it backs
    # up /storage/backup to the external drive and never touches ssd0. With the drive
    # out of the picture that is exactly the backup you still want running.
    systemd.services =
      if cfg.enable then
        lib.genAttrs cfg.services (_: {
          unitConfig.RequiresMountsFor = [ folders.mounts.ssd0 ];
        })
        // {
          # Systemd leaves services whose mount is missing inactive, not failed, so nothing would
          # show at login. This one wants the mount without requiring it, and fails in their place.
          ssd0-ready = {
            description = "Check that ${folders.mounts.ssd0} is mounted and prepare its directories";
            after = [ mountUnit ];
            wants = [ mountUnit ];
            before = map (unit: "${unit}.service") cfg.services;
            wantedBy = [ "multi-user.target" ];
            path = [ pkgs.util-linux ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = ''
              if ! mountpoint -q ${folders.mounts.ssd0}; then
                echo "${folders.mounts.ssd0} is not mounted, so the services on it are down" >&2
                exit 1
              fi
              systemd-tmpfiles --create ${pkgs.writeText "ssd0-tmpfiles.conf" (lib.concatLines cfg.tmpfiles)}
            '';
          };
        }
      else
        lib.genAttrs cfg.services (_: {
          enable = off;
        });
    systemd.timers = lib.mkIf (!cfg.enable) (
      lib.genAttrs cfg.timers (_: {
        enable = off;
      })
    );
  };
}
