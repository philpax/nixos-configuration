# Turns the screen between portrait and landscape. The tile in Noctalia's control center runs this.
#
#   rotate-screen           turn it
#   rotate-screen status    print "portrait" or "landscape"
{ config, pkgs, ... }:
let
  rotate-screen = pkgs.writeShellApplication {
    name = "rotate-screen";
    runtimeInputs = [
      config.programs.umbriel.package
      pkgs.jq
      pkgs.procps
    ];
    text = ''
      transform=$(umbriel outputs --json | jq -r '.[] | select(.name == "DSI-1") | .transform')
      state=portrait next=90
      [[ $transform == normal ]] || state=landscape next=normal
      if [[ ''${1-} == status ]]; then
        echo "$state"
        exit
      fi

      # The touchpad has the size of the keyboard at the time that it opened.
      pkill -x touchpad-panel || true
      # Umbriel turns the touchscreen along, but not yet the pen. In landscape the top of the phone is on the left.
      umbriel config set 'output."DSI-1".transform' "\"$next\""
    '';
  };
in
{
  environment.systemPackages = [ rotate-screen ];
}
