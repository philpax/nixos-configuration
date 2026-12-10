{ config, lib, pkgs, ... }:
{
  imports = [ ./portable.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.networkmanager.enable = true;

  # Default display manager; machines that pick another one (e.g. the
  # Noctalia greeter in common-noctalia-desktop) override this.
  services.displayManager.sddm.enable = lib.mkDefault true;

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
