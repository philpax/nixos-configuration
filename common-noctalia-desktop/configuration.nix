# Noctalia-family desktop layer: Umbriel compositor, Noctalia shell, Luciole
# file manager, and the Noctalia Greeter (greetd) login. The family
# components are pinned as flake inputs — the `cachix` branch head is the
# newest commit CI has cached — and their binaries come from the project's
# Cachix; the rest of the system stays on the nixpkgs channel like everywhere
# else in this repo. Machine-agnostic plumbing comes from
# common-dev-desktop/base.nix, shared with the niri + quickshell layer.
{ config, lib, pkgs, ... }:

let
  # Bump these to pull in newer family commits; only commits CI has already
  # cached (the `cachix` branch heads) come down from the binary cache below.
  revs = {
    noctalia = "5793801a97637743c9bdd9d5c9862f78d288ccd3";
    umbriel = "6bd4b4b27eb1b992c8f7cf4fc1f96f63b816f5a5";
    luciole = "fec4265c3a3fc55834972b47eed1b527b6afa2c6";
    greeter = "ae4db8dbcc10662e5f63900b781e77905d3f5e61";
  };
  familyFlake = repo: rev:
    builtins.getFlake "git+https://github.com/noctalia-dev/${repo}?rev=${rev}";
in
{
  imports = [
    ../common-dev-desktop/base.nix
    (familyFlake "noctalia" revs.noctalia).nixosModules.default
    (familyFlake "umbriel" revs.umbriel).nixosModules.default
    (familyFlake "luciole" revs.luciole).nixosModules.default
    (familyFlake "noctalia-greeter" revs.greeter).nixosModules.default
  ];

  # Family binaries are prebuilt on the project's Cachix; without this every
  # rev bump would compile Noctalia locally.
  nix.settings = {
    extra-substituters = [ "https://noctalia.cachix.org" ];
    extra-trusted-public-keys = [ "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4=" ];
  };

  programs.noctalia = {
    enable = true;
    # NetworkManager, Bluetooth, UPower and power-profiles-daemon (mkDefault).
    recommendedServices.enable = true;
  };

  # Umbriel has built-in Xwayland, so no xwayland-satellite; the module
  # registers the session for the greeter and wires xdg-desktop-portal-umbriel.
  programs.umbriel.enable = true;

  programs.luciole.enable = true;

  # The greeter replaces SDDM (common-desktop's mkDefault true).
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