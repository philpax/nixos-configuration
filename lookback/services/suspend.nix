# Suspends the phone two minutes after the screen turns off, unless it is busy. It is busy while it charges,
# plays sound, or has an SSH connection. `systemd-inhibit --what=sleep <command>` keeps it awake for a command.
#
# WiFi is off during suspend, so nothing arrives. The phone therefore wakes every 15 minutes and stays awake for
# 30 to 45 seconds, with the screen off, so that programs can fetch messages. The power key and the Bixby key wake
# it at any time.
{ lib, pkgs, ... }:
let
  # The checks only use shell builtins, so they start no processes.
  auto-suspend = pkgs.writeShellScript "auto-suspend" ''
    interval=15
    checks=8 # in a row, for two minutes
    checksAfterWake=2 # in a row, if the clock woke the phone and the screen stayed off

    screenIsOff() {
      local state
      for file in /sys/class/drm/card*-DSI-1/dpms; do
        read -r state < "$file" && [[ $state == Off ]] && return
      done
      return 1
    }

    isBusy() {
      local online key state address rest
      read -r online < /sys/class/power_supply/max77865-charger/online && [[ $online == 1 ]] && return

      for file in /proc/asound/card*/pcm*/sub*/status; do
        read -r key state < "$file" && [[ $state == RUNNING ]] && return
      done

      # Connections to port 22 (0x16) that are established (01)
      for file in /proc/net/tcp /proc/net/tcp6; do
        while read -r _ address _ state rest; do
          [[ $address == *:0016 && $state == 01 ]] && return
        done < "$file"
      done
      return 1
    }

    # Nothing writes to the pipe, so read is the timer.
    exec {timer}<> <(:)
    quiet=0
    while :; do
      read -r -t "$interval" -u "$timer" _
      if screenIsOff && ! isBusy; then
        quiet=$((quiet + 1))
      else
        quiet=0
      fi
      if ((quiet >= checks)); then
        quiet=$((checks - checksAfterWake))
        ${lib.getExe' pkgs.systemd "systemctl"} suspend || true
      fi
    done
  '';
in
{
  # nixos-note8 leaves suspend off by default.
  systemd.sleep.settings.Sleep.AllowSuspend = true;

  # The timer wakes the phone from suspend. Its service has nothing to do.
  systemd.timers.wake-to-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/15";
      WakeSystem = true;
      AccuracySec = "1s";
    };
  };
  systemd.services.wake-to-sync = {
    description = "Wake the phone from suspend";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe' pkgs.coreutils "true";
    };
  };

  systemd.user.services.auto-suspend = {
    description = "Suspend while the screen is off";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = auto-suspend;
      Restart = "on-failure";
    };
  };
}
