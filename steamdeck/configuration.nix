# Steam Deck: SteamOS with Nix and system-manager, through ../common/steamos.
{
  _class,
  config,
  pkgs,
  ...
}:
let
  upgrade = "${config.philpax.steamos.machine}-upgrade";
  # The session environment puts Nix's programs first. Steam and Game Mode expect SteamOS's own
  # python, ffmpeg, and so on, so those services look there first.
  hostPathFirst = ''
    [Service]
    Environment="PATH=/usr/local/bin:/usr/bin:/run/system-manager/sw/bin:/nix/var/nix/profiles/default/bin"
  '';
  roomToUpgrade = pkgs.writeShellScript "room-to-upgrade" ''
    available=$(/usr/bin/df --output=avail -BG /home | /usr/bin/tail -n1 | /usr/bin/tr -dc 0-9)
    if [ "$available" -lt 25 ]; then
      echo "skipping the upgrade: /home has $available GiB free, and it needs 25"
      exit 1
    fi
  '';
in
{
  imports = [
    ../common/all/configuration.nix
    ../common/ai-use/configuration.nix
    ../common/desktop/configuration.nix
    ../common/dev/configuration.nix
    ../common/dev-desktop/configuration.nix
    ../common/steamos/configuration.nix
  ]
  ++ import ../lib/modules.nix _class ./.;

  nixpkgs.hostPlatform = "x86_64-linux";
  mainUser = "deck";
  philpax.steamos.machine = "steamdeck";

  environment.etc = {
    "systemd/user/gamescope-session.service.d/path.conf".text = hostPathFirst;
    "systemd/user/steam-launcher.service.d/path.conf".text = hostPathFirst;
  };

  # SteamOS's own link, which NetworkManager can replace with a file that lacks Tailscale's search
  # domain. Nix's glibc cannot load SteamOS's resolve NSS module, so it needs that domain to look up
  # machines by their short names.
  systemd.tmpfiles.rules = [
    "L+ /etc/resolv.conf - - - - ../run/systemd/resolve/stub-resolv.conf"
  ];

  # The store shares /home with the games, and an upgrade can briefly need a second copy of the
  # system: upgrade only on mains power with room to spare.
  systemd.services.${upgrade} = {
    unitConfig.ConditionACPower = true;
    serviceConfig.ExecCondition = roomToUpgrade;
  };

  systemd.services.nix-gc = {
    description = "Delete old system generations and unused store paths";
    restartIfChanged = false;
    serviceConfig.Type = "oneshot";
    script = "/nix/var/nix/profiles/default/bin/nix-collect-garbage --delete-older-than 7d";
    startAt = "weekly";
    after = [ "${upgrade}.service" ];
  };
  systemd.timers.nix-gc.timerConfig.Persistent = true;
}
