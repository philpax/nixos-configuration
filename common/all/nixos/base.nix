{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [ /etc/nixos/hardware-configuration.nix ];

  config =
    let
      locale = "en_AU.UTF-8";
    in
    {
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];

      # Defaults, because lookback has its own kernel and no EFI firmware.
      boot.loader.systemd-boot.enable = lib.mkDefault true;
      boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
      boot.kernelPackages = lib.mkDefault (
        if config.boot.zfs.enabled then pkgs.linuxPackages else pkgs.linuxPackages_latest
      );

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

      # Activation keeps the uid of an account that already exists, whatever is declared here, and
      # units that name the declared one would then wait for a user manager that never starts.
      system.preSwitchChecks.mainUserUid =
        let
          declared = toString config.users.users.${config.mainUser}.uid;
        in
        ''
          if actual=$(${pkgs.coreutils}/bin/id -u ${config.mainUser} 2>/dev/null) && [ "$actual" != ${declared} ]; then
            echo "${config.mainUser} has uid $actual, but the configuration declares ${declared}." >&2
            exit 1
          fi
        '';

      users.groups.editabledata = { };

      users.users.${config.mainUser} = {
        isNormalUser = true;
        # Declared so that units and mounts can refer to it.
        uid = lib.mkDefault 1000;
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
          "kvm"
          "dialout"
          "uucp"
          "editabledata"
          "input"
          "uinput"
        ];
        openssh.authorizedKeys.keyFiles = [ ../dotfiles/.ssh/authorized_keys ];
      };
    };
}
