# A nested desktop application, not a replacement for SteamOS's compositor.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  python = pkgs.python3.withPackages (python: [ (python.python-xlib or python.xlib) ]);
  tools = with pkgs; [
    niri
    xwayland-satellite
    fuzzel
    mako
    swaybg
    volantes-cursors
    wl-clipboard
    playerctl
    libnotify
    jq
    brightnessctl
    pavucontrol
    networkmanagerapplet
    procps
    lm_sensors
    curl
    duf
  ];
  startup = pkgs.writeShellScript "frame-niri-startup" ''
    ${python}/bin/python3 ${../niri-host-cursor.py} &
    ${config.philpax.quickshell.package}/bin/qs -p ${../../common/dev-desktop/dotfiles/.config/quickshell} &
    ${pkgs.mako}/bin/mako &
    wallpaper="$HOME/wallpapers/16x9/Half_Life_2_Episode_Three_concept_2.jpg"
    if [ -r "$wallpaper" ]; then
      ${pkgs.swaybg}/bin/swaybg -i "$wallpaper" -m fill &
    else
      ${pkgs.swaybg}/bin/swaybg -c '#202020' &
    fi
  '';
  niriConfig = pkgs.writeTextFile {
    name = "frame-niri.kdl";
    text = ''
      include "${../../common/dev-desktop/dotfiles/.config/niri/config.kdl}"

      input {
          mod-key-nested "Super"
      }

      spawn-at-startup "${startup}"

      binds {
          Mod+D { spawn "fuzzel"; }
      }
    '';
    # The other machines run a fork, whose additions this niri would reject.
    checkPhase = "${pkgs.niri}/bin/niri validate --config $target";
  };
  launcher = pkgs.writeShellScriptBin "frame-niri" ''
    export PATH=${lib.makeBinPath tools}:/run/system-manager/sw/bin:/usr/bin:$PATH
    export XDG_DATA_DIRS=${pkgs.volantes-cursors}/share:/run/system-manager/sw/share:/usr/local/share:/usr/share:''${XDG_DATA_DIRS:-}
    export XCURSOR_PATH=${pkgs.volantes-cursors}/share/icons:/usr/share/icons
    # The upstream package's nested X11 backend loads these libraries at runtime.
    export LD_LIBRARY_PATH=${
      lib.makeLibraryPath (
        with pkgs;
        [
          libX11
          libXcursor
          libXrandr
          libXi
          libXinerama
          libXxf86vm
          libxcb
          libxkbcommon
        ]
      )
    }:''${LD_LIBRARY_PATH:-}
    exec ${python}/bin/python3 ${../niri-launch.py} \
      --niri ${pkgs.niri}/bin/niri \
      --dbus-run-session ${pkgs.dbus}/bin/dbus-run-session \
      --config ${niriConfig}
  '';
  desktop = pkgs.makeDesktopItem {
    name = "frame-niri";
    desktopName = "Niri Desktop";
    comment = "Open a nested niri desktop inside gamescope";
    exec = "${launcher}/bin/frame-niri";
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
