# What the session needs besides the compositor and shell in noctalia.nix.
{ lib, pkgs, ... }:
let
  # Steam, Wine, and what goes with them. lookback is aarch64.
  x86 = pkgs.stdenv.hostPlatform.isx86_64;
in
{
  programs.dconf.enable = true;
  environment.pathsToLink = [ "/share/gsettings-schemas" ];
  services.gvfs.enable = true;
  services.udisks2.enable = true;
  services.upower.enable = true;
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
  services.udev.packages = [ pkgs.libgphoto2 ];

  # Enable 32-bit graphics support for Wine etc.
  hardware.graphics.enable32Bit = x86;

  programs.steam.enable = x86;

  # gpu-screen-recorder (sets cap_sys_admin on gsr-kms-server to avoid root prompts)
  programs.gpu-screen-recorder.enable = x86;

  security.polkit.enable = true;

  environment.systemPackages =
    import ../packages/session.nix { inherit pkgs; }
    ++ (with pkgs; [
      glib # provides gsettings
      gsettings-desktop-schemas # provides org.gnome.desktop.interface schema
      nwg-look # GTK theme/icon/cursor/font configuration
      polkit_gnome
      nautilus
      ffmpegthumbnailer # video thumbnails/previews in nautilus
      file-roller
      gvfs
      samba
      wsdd
    ])
    ++ lib.optional x86 pkgs.gpu-screen-recorder
    ++ (with pkgs; [
      slurp
      art
    ])
    ++ lib.optionals x86 (
      with pkgs;
      [
        # Wine (Full variant includes wine-mono)
        wineWow64Packages.stableFull
        winetricks
        umu-launcher # run arbitrary Windows apps/installers under Proton (umu-run)

        quickemu
        quickgui

        appimage-run
      ]
    );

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

  xdg.portal.config.common.default = [ "gtk" ];

  # Belt-and-braces against the Realtime-portal leak (flatpak/xdg-desktop-portal#1416).
  # 1.21.1 and later should fix the leak itself; these caps just ensure that if
  # it ever recurs, the portal gets killed quickly instead of burning tens of GB
  # of swap.
  systemd.user.services.xdg-desktop-portal.serviceConfig = {
    MemoryMax = "512M";
    MemorySwapMax = "0";
    RuntimeMaxSec = "1h";
    Restart = "always";
  };

  services.gnome.gcr-ssh-agent.enable = false;
}
