{ config, pkgs, ... }:
{
  imports = [ ./portable.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.networkmanager.enable = true;

  services.displayManager.sddm.enable = true;

  # Audio with pipewire
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;  # for .local hostname resolution
  };

  # Headers for building against CUPS.
  environment.systemPackages = [ pkgs.cups.dev ];

  fonts.enableDefaultPackages = true;

  programs.firefox.enable = true;
}
