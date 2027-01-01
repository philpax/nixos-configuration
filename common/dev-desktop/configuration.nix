# The desktop: the Umbriel compositor, the Noctalia shell and greeter, and the applications. The
# session is in nixos/, because SteamOS has its own. The Steam Deck only uses the applications, and
# Frame nests Umbriel in SteamOS's session.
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

  fonts.packages = [
    (pkgs.callPackage ./packages/cozette-ui.nix { cozette = pins.inputs.cozette; })
  ];

  # vesktop's nixpkgs recipe still pins pnpm 10.29.2 (build-time only).
  nixpkgs.config.permittedInsecurePackages = [ "pnpm-10.29.2" ];

  environment.systemPackages = builtins.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform) (
    with pkgs;
    [
      blackbird

      # Trialling ghostty as the primary terminal (spawned by the compositor).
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
      krita
      chromium

      # Keyboard configurator (Kaleidoscope)
      chrysalis

      prismlauncher
    ]
  );
}
