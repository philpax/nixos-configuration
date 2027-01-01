# Krita chooses X11, where the S Pen is offset at this display scale. On Wayland its canvas only
# updates without the GPU. Krita writes to kritadisplayrc, so this only creates it if it is missing.
{ config, ... }:
{
  nixpkgs.overlays = [
    (final: prev: {
      krita = final.symlinkJoin {
        inherit (prev.krita) name meta;
        paths = [ prev.krita ];
        nativeBuildInputs = [ final.makeWrapper ];
        postBuild = "wrapProgram $out/bin/krita --set-default QT_QPA_PLATFORM wayland";
      };
    })
  ];

  systemd.user.tmpfiles.users.${config.mainUser}.rules = [
    "f %h/.config/kritadisplayrc 0644 - - - [General]\\nOpenGLRenderer=none\\n"
  ];
}
