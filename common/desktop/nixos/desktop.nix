{ lib, pkgs, ... }:
{
  networking.networkmanager.enable = true;

  # A layer with its own greeter overrides this.
  services.displayManager.sddm.enable = lib.mkDefault true;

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
    nssmdns4 = true;
  };

  # Headers for building against CUPS.
  environment.systemPackages = [ pkgs.cups.dev ];

  fonts.enableDefaultPackages = true;

  programs.firefox.enable = true;
}
