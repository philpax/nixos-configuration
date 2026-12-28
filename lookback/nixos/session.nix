# The desktop from common/dev-desktop, on a touchscreen without a keyboard.
{
  config,
  pkgs,
  ...
}:
let
  # Umbriel turns the screen on for any key before it runs the keybind, so the keybind cannot tell
  # whether the screen was off. The kernel logs when the display starts.
  powerKey = pkgs.writeShellScriptBin "power-key" ''
    on=$(journalctl -k -b -g 'decon: CRTC enabled' -n 1 -o short-monotonic | sed -nE 's/^\[ *([0-9.]+)\].*/\1/p')
    if awk -v on="$on" '{ exit !($1 - on > 1.5) }' /proc/uptime; then
      exec noctalia msg dpms-off
    fi
  '';
in
{
  # The greeter needs a keyboard, so the first session starts without it.
  services.greetd.settings.initial_session = {
    user = config.mainUser;
    command = "${config.programs.umbriel.package}/bin/start-umbriel";
  };

  environment.systemPackages = [
    powerKey
    pkgs.wvkbd # the on-screen keyboard
  ];

  # Panfrost only counts the GPU time of each program, which the bar shows, when this is on.
  services.udev.extraRules = ''
    ACTION=="bind", SUBSYSTEM=="platform", DRIVER=="panfrost", ATTR{profiling}="1"
  '';
}
