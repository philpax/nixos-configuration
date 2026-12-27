# The desktop from common/dev-desktop, nested in gamescope as an application rather than replacing
# SteamOS's compositor.
{ lib, pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  inherit ((import ../../lib/pins.nix).inputs) noctalia umbriel;
  # The project's cache has no aarch64 packages, so Frame builds these itself.
  compositor = umbriel.packages.${system}.default;
  shell = noctalia.packages.${system}.default;
  tools = import ../../common/dev-desktop/packages/session.nix { inherit pkgs; } ++ [
    compositor
    shell
  ];
  umbrielConfig = pkgs.writeTextFile {
    name = "frame-umbriel.toml";
    text = ''
      [include]
      files = [ "${../../common/dev-desktop/dotfiles/.config/umbriel/common.toml}" ]

      [include.optional]
      files = [ "~/.config/umbriel/workspaces.toml" ]

      # Umbriel uses Alt when it is nested, to leave Super to the desktop around it. There is none.
      [general]
      mod_key = "Super"
    '';
    checkPhase = "HOME=$TMPDIR ${lib.getExe compositor} config validate -c $target";
  };
  launcher = pkgs.writeShellScriptBin "frame-umbriel" ''
    export PATH=${lib.makeBinPath tools}:/run/system-manager/sw/bin:/usr/bin:$PATH
    export XDG_DATA_DIRS=${pkgs.volantes-cursors}/share:/run/system-manager/sw/share:/usr/local/share:/usr/share:''${XDG_DATA_DIRS:-}
    export XCURSOR_PATH=${pkgs.volantes-cursors}/share/icons:/usr/share/icons
    exec ${pkgs.python3}/bin/python3 ${../umbriel-launch.py} \
      --umbriel ${lib.getExe compositor} \
      --dbus-run-session ${pkgs.dbus}/bin/dbus-run-session \
      --config ${umbrielConfig}
  '';
  desktop = pkgs.makeDesktopItem {
    name = "frame-umbriel";
    desktopName = "Umbriel Desktop";
    comment = "Open a nested desktop inside gamescope";
    exec = "${launcher}/bin/frame-umbriel";
    icon = "preferences-desktop";
    categories = [ "Utility" ];
    extraConfig.X-Steam-Controller-Template = "Desktop";
  };
in
{
  environment.systemPackages = tools ++ [
    launcher
    desktop
  ];
}
