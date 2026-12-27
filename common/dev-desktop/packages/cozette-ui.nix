# Cozette's bitmaps with the right spacing for Pango, as the family CozetteUI. The font declares most
# characters half an em wide, which Pango rounds from 6.5 pixels to 7, while the bitmaps are drawn for
# 6. Qt read the 6 from the BDF version, which Pango does not support. The separate name leaves
# Cozette itself, and so the terminals, as they are. Qt also chose the variant with crossed sevens.
{
  cozette,
  python3,
  runCommand,
}:
runCommand "cozette-ui-${cozette.version}"
  {
    nativeBuildInputs = [ (python3.withPackages (python: [ python.fonttools ])) ];
  }
  ''
    mkdir -p $out/share/fonts/misc
    for font in cozettecrossedseven cozettecrossedseven_hidpi; do
      python3 ${./cozette-ui.py} ${cozette}/share/fonts/misc/$font.otb $out/share/fonts/misc/$font-ui.otb
    done
  ''
