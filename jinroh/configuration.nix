{ config, pkgs, ... }:

{
  imports = [
    ../common/all/configuration.nix
    ../common/desktop/configuration.nix
  ];

  system.stateVersion = "24.11";

  networking.hostName = "jinroh";

  system.autoUpgrade.enable = true;

  services.displayManager.plasma-login-manager.enable = true;
  services.desktopManager.plasma6.enable = true;

  # Blackbird compilation
  environment.systemPackages = with pkgs; [
    rustup
    clang
    lld
    pkg-config
  ];

  users.users.${config.mainUser}.packages = with pkgs; [
    kdePackages.kate
  ];

  services.displayManager.autoLogin.enable = true;
  services.displayManager.autoLogin.user = config.mainUser;
}
