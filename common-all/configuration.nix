{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    /etc/nixos/hardware-configuration.nix
    ./portable.nix
    (import ./services { inherit config lib pkgs; })
    (import ./programs { inherit config pkgs; })
  ];

  config =
    let
      locale = "en_AU.UTF-8";
    in
    {
      system.autoUpgrade.enable = lib.mkDefault true;
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];

      boot.kernelPackages =
        if config.boot.zfs.enabled then pkgs.linuxPackages else pkgs.linuxPackages_latest;

      time.timeZone = lib.mkDefault "Europe/Stockholm";
      i18n.defaultLocale = locale;
      i18n.supportedLocales = [ "${locale}/UTF-8" ];
      # LC_ALL dominates LANG and every per-category variable, so the categories
      # would only repeat it.
      i18n.extraLocaleSettings = {
        LC_ALL = locale;
      };

      networking.nameservers = [
        "1.1.1.1"
        "1.0.0.1"
        "8.8.8.8"
        "8.8.4.4"
      ];

      users.groups.editabledata = { };

      users.users.${config.mainUser} = {
        isNormalUser = true;
        description = config.mainUser;
        shell = pkgs.fish;
        # Rootless Podman maps container uids into this range and needs a
        # persistent user manager for long-lived rootless services.
        autoSubUidGidRange = true;
        linger = true;
        # Do not add the Docker or Podman API groups here: either socket grants
        # control equivalent to root for the corresponding engine.
        extraGroups = [
          "networkmanager"
          "wheel"
          "libvirtd"
          "kvm"
          "dialout"
          "plugdev"
          "uucp"
          "editabledata"
          "input"
          "uinput"
        ];
        openssh.authorizedKeys.keys = [
          "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDwvEVMGi643L4ufnpEPLHgSIBs2pN1BMG7Z2SGlKPf8N/SjpjKmyUE9NJw1ACb/wQ7D83c+r1QSbW4PUgq1uIuLdOteNj6+QeTiXKW3rmDIQQy0TzV0v/KP5YxK2EXCtr1Bv7Ca/WVLcUzIkvp8xzvXXgB58FbrveRzBYMIiieQYXMvd70HkliccrczyIc0x2mE8KqXy3/TFnZHAw96AenIPcifLenQgSIDsds1JTJoyNWHNa1ac/UKrlzKqNzX2apdL8vX2W+FeR/IZ+Mi86coGR42LJvktYWexqs+876UhMvha4L5toKkqVMf/JH7E3YUt/TbXBykR2rRyxrzYpFUWrk/wL+si30YWK+6a4jD8RDtGzKy+sWM7xitJPaamE9k3bSmexBu3wSc8UCvWyOmHs/YAoFeJIKUET7b3sRKMZbt2tmR//JJdL+PdUsxX7T1JJt/z0wbFK+ENYJVPYUE/B/o8isBkpBdy0pJs7SVjT52wM0JrMqaqAN8HrfUzKt9N8HTaztCGjv86y/avH9it1gERDMTef6HaXROiQngdrChOjQ0nysfIxnsh48usD+p8VbXb54VZM0wRmPUgoUKZbro7AsHvtCNfNI1oBHYFTTIZsGHML5Ho8OlZ8XVTgaIufZc+ZkYN2lRXZPwhQwiIg3Kz0kMP5Uo4onMJOIJw== me@philpax.me"
        ];
      };
    };
}
