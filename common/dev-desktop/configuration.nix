# Applications for the niri desktop and Frame's Desktop Mode. The niri session itself (compositor,
# panels, portals, helpers) is in nixos/, because Frame runs its own nested one.
{
  _class,
  lib,
  pkgs,
  ...
}:
let
  blackbird =
    (builtins.getFlake "git+https://github.com/philpax/blackbird?rev=d11b27892234fd84ac96ac75137c5fd92b5470a6")
    .packages.${pkgs.stdenv.hostPlatform.system}.default;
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

      # Games
      prismlauncher
    ]
  );
}
