# Suspends the phone two minutes after the screen turns off, unless it is busy. It is busy while it charges,
# plays sound, or has an SSH connection. `systemd-inhibit --what=sleep <command>` keeps it awake for a command.
#
# WiFi is off during suspend, so nothing arrives. The power key, the Bixby key, and the clock wake the phone.
{ lib, pkgs, ... }:
let
  # The checks only use shell builtins, so they start no processes.
  auto-suspend = pkgs.writeShellScript "auto-suspend" ''
    interval=15
    checks=8 # in a row, for two minutes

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
        quiet=0
        ${lib.getExe' pkgs.systemd "systemctl"} suspend || true
      fi
    done
  '';
in
{
  # nixos-note8 leaves suspend off by default.
  systemd.sleep.settings.Sleep.AllowSuspend = true;

  # This does not start by itself. In one of about ten suspends, the WiFi firmware crashed when the phone woke,
  # and WiFi stayed off until a restart. `systemctl --user start auto-suspend` turns it on.
  systemd.user.services.auto-suspend = {
    description = "Suspend while the screen is off";
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = auto-suspend;
      Restart = "on-failure";
    };
  };
}
