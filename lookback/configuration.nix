# Samsung Galaxy Note 8 (SM-N950F, Exynos 8895), running from a microSD card.
{
  _class,
  config,
  ...
}:
{
  imports = [
    ../common/all/configuration.nix
    ../common/ai-use/configuration.nix
    ../common/desktop/configuration.nix
    ../common/dev/configuration.nix
    ../common/dev-desktop/configuration.nix
    (import ../lib/pins.nix).inputs.nixos-note8.nixosModules.default
  ]
  ++ import ../lib/modules.nix _class ./.;

  # nixos-note8 describes the hardware, including the kernel, the filesystem, and the boot image.
  # common/all imports this file, so it has to exist, but it is empty on the phone.
  disabledModules = [ /etc/nixos/hardware-configuration.nix ];
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;

  system.stateVersion = "26.11";

  nixpkgs.hostPlatform = "aarch64-linux";
  networking.hostName = "lookback";

  # build.sh copies the unsigned results of another machine here.
  nix.settings.trusted-users = [ config.mainUser ];

  # An always-on agent daemon would drain the battery. Makima works without it.
  services.paseo.enable = false;

  # fish turns this on, and it takes minutes of CPU time after each update.
  documentation.man.cache = {
    enable = false;
    generateAtRuntime = false;
  };
}
