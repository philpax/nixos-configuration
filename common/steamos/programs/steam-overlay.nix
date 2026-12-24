# Lets Steam start Nix applications. Steam preloads its overlay into everything it launches, and the
# overlay needs libGL.so.1. Nix's loader does not search SteamOS's libraries, so the application
# would exit before it started.
#
# Each command that a desktop entry runs becomes a script. SteamOS's shell runs it, because a Nix
# one would fail in the same way. Under Steam it puts Nix's libGL on the library path; otherwise it
# only starts the application.
{ lib, pkgs, ... }:
{
  environment.extraSetup = ''
    for entry in "$out"/share/applications/*.desktop; do
      [ -e "$entry" ] || continue
      # Steam copies the command from the entry, so an absolute path would bypass the script.
      sed -E 's|^((Try)?Exec=)/nix/store/[^/ ]+/bin/|\1|' "$entry" > entry.desktop
      if ! cmp -s entry.desktop "$entry"; then
        rm "$entry"
        cp entry.desktop "$entry"
      fi
      for name in $(sed -nE 's/^Exec=([^ /"]+).*/\1/p' entry.desktop | sort -u); do
        # A link is a command that has not been replaced yet.
        [ -L "$out/bin/$name" ] || continue
        target=$(readlink "$out/bin/$name")
        rm "$out/bin/$name"
        cat > "$out/bin/$name" <<EOF
    #!/bin/sh
    case \$LD_PRELOAD in
      *gameoverlayrenderer.so*)
        export LD_LIBRARY_PATH="${lib.getLib pkgs.libglvnd}/lib\''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
        ;;
    esac
    exec $target "\$@"
    EOF
        chmod +x "$out/bin/$name"
      done
    done
  '';
}
