{ pkgs, ... }:

let
  inherit ((import ../../../lib/pins.nix).inputs)
    luciole
    noctalia
    noctalia-greeter
    umbriel
    ;
in
{
  imports = [
    ../../dev-desktop/base/session.nix
    luciole.nixosModules.default
    noctalia.nixosModules.default
    noctalia-greeter.nixosModules.default
    umbriel.nixosModules.default
  ];

  # Without the project's cache, every update would compile Noctalia locally.
  nix.settings = {
    extra-substituters = [ "https://noctalia.cachix.org" ];
    extra-trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

  programs.noctalia = {
    enable = true;
    # NetworkManager, Bluetooth, UPower, and power-profiles-daemon.
    recommendedServices.enable = true;
  };

  # Umbriel runs Xwayland itself, and its module registers the session and the portal.
  programs.umbriel.enable = true;

  programs.luciole.enable = true;

  # What the dotfiles' scripts and bar plugin run by name, beyond the shared session packages.
  environment.systemPackages = with pkgs; [
    curl
    jq
    python3
  ];

  services.displayManager.sddm.enable = false;
  services.displayManager.noctalia-greeter = {
    enable = true;
    settings = {
      session.default = "umbriel";
      cursor = {
        theme = "volantes_light_cursors";
        path = "${pkgs.volantes-cursors}/share/icons";
        size = 24;
      };
      keyboard.layout = "us";
    };
  };
}
