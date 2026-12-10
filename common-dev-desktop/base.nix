# Machine-agnostic base shared by common-dev-desktop (niri + quickshell bar)
# and common-noctalia-desktop (Noctalia family): services, polkit, portal
# hardening, and the packages neither desktop layer replaces. The
# shell-specific pieces (compositor, bar, notifications, locker, launcher,
# wallpaper, night light, Xwayland helper, compositor-specific portal
# backends) live in the layer that uses them.
{ config, pkgs, ... }:

{
  imports = [ ./portable.nix ];

  nixpkgs.overlays = [ (import ./xdg-desktop-portal/overlay.nix) ];

  programs.dconf.enable = true;
  environment.pathsToLink = [ "/share/gsettings-schemas" ];
  services.gvfs.enable = true;
  services.udisks2.enable = true;
  services.upower.enable = true;
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
  services.udev.packages = [ pkgs.libgphoto2 ];

  # Enable 32-bit graphics support for Wine etc.
  hardware.graphics.enable32Bit = true;

  programs.steam.enable = true;

  # gpu-screen-recorder (sets cap_sys_admin on gsr-kms-server to avoid root prompts)
  programs.gpu-screen-recorder.enable = true;

  security.polkit.enable = true;

  environment.systemPackages = with pkgs; [
    glib  # provides gsettings
    gsettings-desktop-schemas  # provides org.gnome.desktop.interface schema
    nwg-look  # GTK theme/icon/cursor/font configuration
    fuzzel  # dmenu backend for audio-action.sh / window-action.sh
    polkit_gnome
    pavucontrol
    brightnessctl
    playerctl
    nautilus
    ffmpegthumbnailer  # video thumbnails/previews in nautilus
    file-roller
    networkmanagerapplet
    volantes-cursors
    gvfs
    samba
    wsdd
    wl-clipboard
    wf-recorder
    gpu-screen-recorder
    slurp
    libnotify
    art

    # Wine (Full variant includes wine-mono)
    wineWow64Packages.stableFull
    winetricks
    umu-launcher  # run arbitrary Windows apps/installers under Proton (umu-run)

    quickemu
    quickgui

    appimage-run
  ];

  systemd.user.services.polkit-gnome-authentication-agent-1 = {
    description = "polkit-gnome-authentication-agent-1";
    wantedBy = [ "graphical-session.target" ];
    wants = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
      Restart = "on-failure";
      RestartSec = 1;
      TimeoutStopSec = 10;
    };
  };

  # Default portal backend; layers add compositor-specific routing on top.
  xdg.portal.config.common.default = [ "gtk" ];

  # Belt-and-braces against the Realtime-portal leak (flatpak/xdg-desktop-portal#1416).
  # The 1.21.1 override above should fix the leak itself; these caps just ensure
  # that if it ever recurs, the portal gets killed quickly instead of burning
  # tens of GB of swap.
  systemd.user.services.xdg-desktop-portal.serviceConfig = {
    MemoryMax = "512M";
    MemorySwapMax = "0";
    RuntimeMaxSec = "1h";
    Restart = "always";
  };

  services.gnome.gcr-ssh-agent.enable = false;
}