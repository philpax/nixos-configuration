{
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 2283;
  immichSecrets = import ../secrets/immich.nix;
  waitForHttp = import ../lib/wait-for-http.nix { inherit pkgs; };

  immichStackerBinary = pkgs.stdenv.mkDerivation {
    name = "immich-stacker";
    # v1.6.0 predates Immich's v3 API: it decodes AssetResponseDto.duration as a
    # string, while the server now sends an integer (milliseconds). That made every
    # run die with `json: cannot unmarshal number into ... duration of type string`
    # (seen 2026-12-06 against Immich 3.4.2). The v3 fix landed in v1.9.0.
    version = "1.10.0";

    src = pkgs.fetchurl {
      url = "https://github.com/mattdavis90/immich-stacker/releases/download/v1.10.0/immich-stacker-linux-amd64";
      sha256 = "sha256-eChBKao+hd5K2p7REWSfasEArSBnLNiI442pcASZq5o=";
    };

    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      mkdir -p $out/bin
      cp $src $out/bin/immich-stacker
      chmod +x $out/bin/immich-stacker
    '';
  };

  # Wait for immich to actually accept requests. After= only orders against the
  # unit reaching "started"; the server then spends a while on migrations and
  # bootstrapping before it binds the port. Without this the stacker dies with
  # `connection refused` whenever the two start together — which is exactly what
  # happened on the 2026-08-01 rebuild, when the Persistent= catch-up run fired
  # during the switch instead of at the usual midnight run.
  waitForImmich = waitForHttp "http://localhost:${toString port}/api/server/version" "immich";

  immichStackerScript = pkgs.writeShellScript "immich-stacker" ''
    set -euo pipefail

    echo "Starting immich-stacker process"

    export IMMICH_API_KEY="${immichSecrets.apiKey}"
    export IMMICH_ENDPOINT="http://localhost:${toString port}/api"
    export IMMICH_MATCH="(?i)\.(JP[E]?G|RW2|RAF|NEF|DNG)$"
    export IMMICH_PARENT="(?i)\.JP[E]?G$"

    ${waitForImmich}
    echo "Running immich-stacker with endpoint: $IMMICH_ENDPOINT"
    if ! ${immichStackerBinary}/bin/immich-stacker; then
        echo "ERROR: immich-stacker failed"
        exit 1
    fi

    echo "immich-stacker process finished successfully"
  '';
in
{
  # The media root is the /var/lib/immich bind on ssd0, so immich goes down with
  # the kill switch.
  services.immich = {
    enable = config.redline.ssd0.enable;
    inherit port;
    package = pkgs.immich;
    host = "0.0.0.0";
    accelerationDevices = null;
  };

  # Same shape as navidrome: mkIf must wrap the whole `users.users` attrset, since
  # merely naming users.users.immich.* instantiates the submodule and it then fails
  # evaluation with no group when the service is off (redline.ssd0.enable = false).
  users.users = lib.mkIf config.services.immich.enable {
    immich.extraGroups = [
      "video"
      "render"
      "editabledata"
    ];
  };

  networking.firewall.allowedTCPPorts = [ port ];

  systemd.services.immich-stacker = {
    description = "Immich Stacker Service";
    # The NixOS immich module produces `immich-server.service` — there is no unit named
    # `immich.service`. Systemd silently ignores ordering against a unit that does not
    # exist, so the dependency this file carried until 2026-08-01 had never once taken
    # effect. Ordering alone is still not sufficient; see the readiness poll in the
    # script above.
    after = [
      "immich-server.service"
      "multi-user.target"
    ];
    wants = [ "immich-server.service" ];

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${immichStackerScript}";
      User = "immich";
      Group = "immich";

      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ ];
      ProtectHome = true;
      NoNewPrivileges = true;

      TimeoutStartSec = "1h";

      StandardOutput = "journal";
      StandardError = "journal";
    };
  };

  systemd.timers.immich-stacker = {
    description = "Daily Immich Stacker Timer";
    wantedBy = [ "timers.target" ];

    timerConfig = {
      # Run every day at midnight (after immich has had time to process)
      OnCalendar = "daily";
      # If the system was off, run as soon as possible
      Persistent = true;
      # Add some randomization to avoid issues if multiple systems run this
      RandomizedDelaySec = "30m";
    };

    unitConfig = {
      Requires = "immich-stacker.service";
    };
  };

  # systemd would otherwise create the media root on the root filesystem, and Immich
  # would write to that.
  systemd.services.immich-server = lib.mkIf config.services.immich.enable {
    unitConfig.RequiresMountsFor = [ config.services.immich.mediaLocation ];
  };

  # The media live behind the /var/lib/immich bind on ssd0.
  redline.ssd0 = {
    services = [
      "immich-stacker"
    ]
    # nixpkgs only defines it while Immich is enabled.
    ++ lib.optional config.redline.ssd0.enable "immich-server";
    timers = [ "immich-stacker" ];
  };

  redline.manualJobs.immich-stacker.title = "Immich Stacker";
}
