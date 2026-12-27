{
  _class,
  pkgs,
  ...
}:

{
  imports = [
    ../common/all/configuration.nix
    ../common/ai-inference/configuration.nix
    ../common/ai-use/configuration.nix
    ../common/desktop/configuration.nix
    ../common/dev/configuration.nix
    ../common/dev-desktop/configuration.nix
  ]
  ++ import ../lib/modules.nix _class ./.;

  system.stateVersion = "25.11";

  nixpkgs.overlays = [
    (import ./overlays/bs-manager.nix)
    (import ./overlays/igpu-offload.nix)
  ];

  networking.hostName = "mindgame";
  philpax.syncthing.device = "mindgame-nixos";

  # Give plenty of time at the boot menu to pick Windows.
  boot.loader.timeout = 60;
  # Push our main NixOS instance to the bottom, so that Windows is next to it.
  boot.loader.systemd-boot.sortKey = "z_nixos";

  # Load the NVIDIA modules in the initrd so the GPU is fully up long before
  # graphical.target. Otherwise the greeter's compositor can open the DRM node
  # while nvidia-drm is still initialising, EGL fails, and the greeter dies
  # without a retry — leaving a black screen at "Reached target Graphical Interface".
  boot.initrd.kernelModules = [
    "nvidia"
    "nvidia_modeset"
    "nvidia_uvm"
    "nvidia_drm"
  ];

  services.xserver.videoDrivers = [ "nvidia" ];

  # Log in on the ultrawide only: the portrait Dell's hotplugging has crashed greeters before.
  services.displayManager.noctalia-greeter.settings.output.name =
    "Microstep MSI MAG342CQR DB6H261C01393";

  # RTX 5090 (Blackwell, sm_120).
  ai.cudaCapabilities = [ "12.0" ];

  swapDevices = [
    {
      device = "/swapfile";
      size = 128 * 1024;
    }
  ];

  environment.systemPackages = with pkgs; [
    android-tools
    bs-manager
  ];

  programs.obs-studio = {
    enable = true;
    package = pkgs.obs-studio.override {
      cudaSupport = true;
    };
    plugins = with pkgs.obs-studio-plugins; [
      obs-backgroundremoval
      obs-pipewire-audio-capture
      obs-vaapi
      obs-gstreamer
      obs-vkcapture
    ];
  };
}
