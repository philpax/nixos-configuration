{ config, pkgs, ... }:
let
  moonshine = builtins.getFlake "github:hgaiser/moonshine/f803a216eb7625bc10f6a72c656b826be37d0a85";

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
    ({ lib, utils, ... }: {
      systemd.services.moonshine = {
        unitConfig.AssertPathExists = configFile;
        serviceConfig.ExecStart = lib.mkForce (
          utils.escapeSystemdExecArgs [
            (lib.getExe cfg.package)
            configFile
          ]
        );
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
