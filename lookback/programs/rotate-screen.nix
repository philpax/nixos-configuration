# Turns the screen. The rotation plugin of Noctalia in lookback/dotfiles runs this.
#
#   rotate-screen normal|90|180|270    turn it: 90 has the top of the phone on the left, 270 on the right
#   rotate-screen status               print the current one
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
      if [[ $1 == status ]]; then
        umbriel outputs --json | jq -r '.[] | select(.name == "DSI-1") | .transform'
        exit
      fi

      # The touchpad has the size of the keyboard at the time that it opened.
      pkill -x touchpad-panel || true
      # Umbriel turns the touchscreen along, and the pen because of map_to_output.
      umbriel config set 'output."DSI-1".transform' "\"$1\""
    '';
  };
in
{
  environment.systemPackages = [ rotate-screen ];
}
