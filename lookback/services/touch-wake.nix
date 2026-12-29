# Turns the touchscreen and the pen off along with the screen, so that only a button wakes it. Umbriel turns the
# screen on for any input and has no setting for that.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  devices = [
    "s6sy761"
    "Wacom W9018 Digitizer"
  ];

  # The kernel closes an inhibited device, which also stops the sensing.
  inhibit = pkgs.writeShellScript "inhibit-touch" ''
    for device in /sys/class/input/input*; do
      read -r name < "$device/name"
      case $name in
        ${lib.concatMapStringsSep "|" lib.escapeShellArg devices}) echo "$1" > "$device/inhibited" ;;
      esac
    done
  '';

  follow-screen = pkgs.writeShellApplication {
    name = "touch-follows-screen";
    runtimeInputs = [
      config.programs.umbriel.package
      pkgs.jq
    ];
    # The first event has the current state.
    text = ''
      umbriel subscribe outputs |
        jq --unbuffered -r '.data[] | select(.name == "DSI-1") | if .powered then 0 else 1 end' |
        while read -r inhibited; do
          ${inhibit} "$inhibited"
        done
    '';
  };
in
{
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="input", ATTR{name}=="${lib.concatStringsSep "|" devices}", RUN+="${lib.getExe' pkgs.coreutils "chgrp"} input %S%p/inhibited", RUN+="${lib.getExe' pkgs.coreutils "chmod"} g+w %S%p/inhibited"
  '';

  systemd.user.services.touch-follows-screen = {
    description = "Turn the touchscreen and the pen off along with the screen";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = lib.getExe follow-screen;
      ExecStopPost = "${inhibit} 0";
      Restart = "always";
      RestartSec = 1;
    };
  };
}
