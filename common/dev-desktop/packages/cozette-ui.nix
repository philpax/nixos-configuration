# Cozette's bitmaps with the right spacing for Pango, as the family CozetteUI. The font declares most
# characters half an em wide, which Pango rounds from 6.5 pixels to 7, while the bitmaps are drawn for
# 6. Qt read the 6 from the BDF version, which Pango does not support. The separate name leaves
# Cozette itself, and so the terminals, as they are. Qt also chose the variant with crossed sevens.
{
  cozette,
  python3,
  runCommand,
  stdenvNoCC,
}:
let
  cli = cozette.packages.${stdenvNoCC.hostPlatform.system}.cozette-cli;
in
runCommand "cozette-ui-${cli.version}"
  {
    nativeBuildInputs = [
      cli
      (python3.withPackages (python: [ python.fonttools ]))
    ];
  }
  ''
    cd ${cozette.outPath}
    mkdir -p $out/share/fonts/misc
    cozette build --format otb --alternate crossed-seven --out "$TMPDIR/cozette.otb"
    cozette build --format otb --alternate crossed-seven --scale 2 --out "$TMPDIR/cozette_hidpi.otb"
    for font in cozette cozette_hidpi; do
      python3 ${./cozette-ui.py} "$TMPDIR/$font.otb" "$out/share/fonts/misc/$font-ui.otb"
    done
  ''
