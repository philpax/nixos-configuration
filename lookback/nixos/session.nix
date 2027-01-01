# The desktop from common/dev-desktop, on a touchscreen without a keyboard.
{
  config,
  pkgs,
  ...
}:
let
  # Umbriel turns the screen on for any key before it runs the keybind, so the keybind cannot tell
  # whether the screen was off. The kernel logs when the display starts. The time is the one of the
  # journal, because the clock of the kernel log stops during suspend.
  powerKey = pkgs.writeShellScriptBin "power-key" ''
    if [[ -z $(journalctl -k -b -q -g 'decon: CRTC enabled' --since=-1.5s -n 1) ]]; then
      exec noctalia msg dpms-off
    fi
  '';
in
{
  # The greeter needs a keyboard, so the first session starts without it.
  services.greetd.settings.initial_session = {
    user = config.mainUser;
    command = "${config.programs.umbriel.package}/bin/start-umbriel";
  };

  environment.systemPackages = [ powerKey ];

  # Panfrost only counts the GPU time of each program, which the bar shows, when this is on.
  services.udev.extraRules = ''
    ACTION=="bind", SUBSYSTEM=="platform", DRIVER=="panfrost", ATTR{profiling}="1"
  '';

  # Ghostty requires OpenGL 4.3 and reads a storage buffer in a vertex shader. The Mali-G71 can run all that
  # it uses, but Mesa reports 3.1, and hides such buffers because writing to them is not safe there. The
  # option vs_ssbo, a patch in nixos-note8, makes one available.
  #
  # Ghostty 1.4.0 sends a tap to programs with the last position of the mouse. The patch corrects that and
  # adds scrolling by touch. lookback/build.sh builds the result, because the build is large for the phone.
  nixpkgs.overlays = [
    (
      _: prev:
      let
        ghostty = prev.ghostty.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ../packages/ghostty-touch.patch ];
          doCheck = false; # the tests are too slow under emulation
        });
      in
      {
        ghostty = prev.symlinkJoin {
          inherit (ghostty) name meta;
          paths = [ ghostty ];
          nativeBuildInputs = [ prev.makeWrapper ];
          passthru.unwrapped = ghostty;
          postBuild = ''
            wrapProgram $out/bin/ghostty \
              --set MESA_GL_VERSION_OVERRIDE 4.3 \
              --set MESA_GLSL_VERSION_OVERRIDE 430 \
              --set PAN_MESA_DEBUG noafbc,vs_ssbo
            # The launcher's entries have the path of the original.
            for file in $(grep -rl ${ghostty}/bin/ghostty ${ghostty}/share/{applications,dbus-1,systemd}); do
              target=$out/''${file#${ghostty}/}
              rm "$target"
              substitute "$file" "$target" --replace-fail ${ghostty}/bin/ghostty $out/bin/ghostty
            done
          '';
        };
      }
    )
  ];
}
