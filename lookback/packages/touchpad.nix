# An on-screen touchpad, in touchpad.c.
{
  lib,
  stdenv,
  cairo,
  pkg-config,
  wayland,
  wayland-protocols,
  wayland-scanner,
  wlr-protocols,
}:
stdenv.mkDerivation {
  name = "touchpad-panel";
  src = ./touchpad.c;
  dontUnpack = true;

  nativeBuildInputs = [
    pkg-config
    wayland-scanner
  ];
  buildInputs = [
    cairo
    wayland
  ];

  buildPhase = ''
    runHook preBuild
    # The layer shell's code refers to xdg-shell.
    for protocol in \
      ${wayland-protocols}/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml \
      ${wlr-protocols}/share/wlr-protocols/unstable/wlr-{layer-shell,virtual-pointer}-unstable-v1.xml; do
      name=$(basename "$protocol" .xml)
      wayland-scanner client-header "$protocol" "$name-client-protocol.h"
      wayland-scanner private-code "$protocol" "$name.c"
    done
    $CC -std=gnu11 -O2 -Wall -Wextra -I. -o touchpad-panel $src ./*.c \
      $(pkg-config --cflags --libs cairo wayland-client) -lm
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin touchpad-panel
    runHook postInstall
  '';

  meta.platforms = lib.platforms.linux;
}
