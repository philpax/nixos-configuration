{
  _class,
  lib,
  pkgs,
  ...
}:
{
  imports = import ../../lib/modules.nix _class ./.;

  environment.systemPackages = builtins.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform) (
    with pkgs;
    [
      jellyfin-desktop
      plezy
      goldendict-ng
      anki-bin
      gthumb
      inlyne
      mpv
      vlc
    ]
  );

  fonts.packages = import ./packages/fonts.nix { inherit pkgs; };
  fonts.fontconfig.defaultFonts = {
    monospace = [
      "Iosevka"
      "Noto Sans Mono CJK JP"
    ];

    sansSerif = [
      "Noto Sans"
      "Noto Sans CJK JP"
    ];

    serif = [
      "Noto Serif"
      "Noto Serif CJK JP"
    ];
  };
}
