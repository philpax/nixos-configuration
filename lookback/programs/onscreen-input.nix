# The on-screen keyboard and the touchpad, which share a place at the bottom of the screen like two tabs.
#
#   onscreen-input keyboard|touchpad    open that one, or close it if it is the one on show
{ config, pkgs, ... }:
let
  onscreen-input = pkgs.writeShellApplication {
    name = "onscreen-input";
    runtimeInputs = [
      config.programs.umbriel.package
      (pkgs.callPackage ../packages/touchpad.nix { })
      pkgs.jq
      pkgs.procps
    ];
    text = ''
      # The touchpad covers the keyboard, which keeps the space free. So the windows only change size when both
      # open or close, and not in between.
      keyboardHeight() {
        umbriel layers --json | jq -r '.[] | select(.namespace == "wvkbd" and .mapped) | .h'
      }

      shown=
      if pkill -x touchpad-panel; then
        shown=touchpad
      elif [[ -n $(keyboardHeight) ]]; then
        shown=keyboard
      fi

      if [[ $1 == "$shown" ]]; then
        pkill -USR1 -x wvkbd-mobintl # hide
        exit
      fi
      [[ -n $shown ]] || pkill -USR2 -x wvkbd-mobintl # show
      [[ $1 == touchpad ]] || exit 0

      for _ in {1..40}; do
        height=$(keyboardHeight)
        [[ -z $height ]] || break
        sleep 0.05
      done
      # Umbriel hides the cursor at each touch, including those on the touchpad.
      trap 'umbriel config unset input.cursor.hide_on_touch' EXIT
      umbriel config set input.cursor.hide_on_touch false
      touchpad-panel "''${height:?the keyboard did not open}"
    '';
  };
in
{
  environment.systemPackages = [
    pkgs.wvkbd
    onscreen-input
  ];
}
