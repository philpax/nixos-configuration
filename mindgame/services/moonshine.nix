{ config, pkgs, ... }:
let
  inherit ((import ../../lib/pins.nix).inputs) moonshine;

  cfg = config.services.moonshine;
  configFile = "${config.users.users.${cfg.user}.home}/.config/moonshine/config.toml";

  stopDesktopSteam = pkgs.writeShellApplication {
    name = "moonshine-stop-desktop-steam";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.procps
    ];
    text = ''
      if pgrep -x steam >/dev/null 2>&1; then
        /run/current-system/sw/bin/steam -shutdown || true
        for _ in $(seq 1 60); do
          pgrep -x steam >/dev/null 2>&1 || break
          sleep 0.5
        done
      fi
    '';
  };
in
{
  imports = [
    moonshine.nixosModules.default
    ({ lib, ... }: {
      systemd.services."moonshine@${cfg.user}" = {
        unitConfig.AssertPathExists = configFile;
        # The empty entry clears the template's ExecStart.
        serviceConfig.ExecStart = lib.mkForce [
          ""
          "${lib.getExe' cfg.package "start-moonshine.sh"} ${configFile}"
        ];
      };
    })
  ];

  services.moonshine = {
    enable = true;
    user = config.mainUser;
    inherit (config.users.users.${config.mainUser}) uid;
    openFirewall = true;
  };

  environment.systemPackages = [ stopDesktopSteam ];
}
