# Applications for the niri desktop and SteamOS's Desktop Mode. The niri session itself is in nixos/,
# because SteamOS has its own session and Frame nests niri in it. Both use the panels in programs/
# and packages/session.nix.
{
  _class,
  lib,
  pkgs,
  ...
}:
let
  pins = import ../../lib/pins.nix;
  blackbird = pins.inputs.blackbird.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = import ../../lib/modules.nix _class ./.;

  # vesktop's nixpkgs recipe still pins pnpm 10.29.2 (build-time only).
  nixpkgs.config.permittedInsecurePackages = [ "pnpm-10.29.2" ];

  environment.systemPackages = builtins.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform) (
    with pkgs;
    [
      blackbird

      # Trialling ghostty as the primary terminal (spawned by niri).
      # If it sticks, drop alacritty here and its dotfiles/blur rules.
      alacritty
      ghostty
      kdePackages.ocean-sound-theme # Ghostty and GTK audible bell sound

      obsidian
      discord
      vesktop
      zed-editor
      foliate
      shotcut
      chromium

      # Keyboard configurator (Kaleidoscope)
      chrysalis

      prismlauncher
    ]
  );
}
