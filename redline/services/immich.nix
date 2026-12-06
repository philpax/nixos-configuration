{ config, lib, pkgs, ... }:
let
    port = 2283;
    immichSecrets = import ../secrets/immich.nix;

    # Download and store immich-stacker binary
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

    # Create the immich-stacker script
    immichStackerScript = pkgs.writeShellScript "immich-stacker" ''
        set -euo pipefail

        echo "Starting immich-stacker process"

        # Set environment variables
        export IMMICH_API_KEY="${immichSecrets.apiKey}"
        export IMMICH_ENDPOINT="http://localhost:${toString port}/api"
        export IMMICH_MATCH="(?i)\.(JP[E]?G|RW2|RAF|NEF|DNG)$"
        export IMMICH_PARENT="(?i)\.JP[E]?G$"

        # Wait for immich to actually accept requests. After= only orders against the
        # unit reaching "started"; the server then spends a while on migrations and
        # bootstrapping before it binds the port. Without this the stacker dies with
        # `connection refused` whenever the two start together — which is exactly what
        # happened on the 2026-08-01 rebuild, when the Persistent= catch-up run fired
        # during the switch instead of at the usual 3 AM.
        echo "Waiting for immich at $IMMICH_ENDPOINT ..."
        i=0
        until ${pkgs.curl}/bin/curl -fsS --max-time 5 \
                "$IMMICH_ENDPOINT/server/version" >/dev/null 2>&1; do
            i=$((i + 1))
            if [ "$i" -ge 60 ]; then
                echo "ERROR: immich did not become ready within 60s"
                exit 1
            fi
            ${pkgs.coreutils}/bin/sleep 1
        done
        echo "immich is up (waited ''${i}s)"

        # Run immich-stacker
        echo "Running immich-stacker with endpoint: $IMMICH_ENDPOINT"
        if ! ${immichStackerBinary}/bin/immich-stacker; then
            echo "ERROR: immich-stacker failed"
            exit 1
        fi

        echo "immich-stacker process finished successfully"
    '';
in
{
  services.immich = {
    enable = true;
    port = port;
    package = pkgs.immich;
    host = "0.0.0.0";
    accelerationDevices = null;
  };

  # Same shape as navidrome: mkIf must wrap the whole `users.users` attrset, since
  # merely naming users.users.immich.* instantiates the submodule and it then fails
  # evaluation with no group when the service is off (redline.ssd0.enable = false).
  users.users = lib.mkIf config.services.immich.enable {
    immich.extraGroups = [ "video" "render" "editabledata" ];
  };
  networking.firewall.allowedTCPPorts = [ port ];

  # Create the systemd service for immich-stacker
  systemd.services.immich-stacker = {
    description = "Immich Stacker Service";
    # The NixOS immich module produces `immich-server.service` — there is no unit named
    # `immich.service`. Systemd silently ignores ordering against a unit that does not
    # exist, so the dependency this file carried until 2026-08-01 had never once taken
    # effect. Ordering alone is still not sufficient; see the readiness poll in the
    # script above.
    after = [ "immich-server.service" "multi-user.target" ];
    wants = [ "immich-server.service" ];

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${immichStackerScript}";
      User = "immich";
      Group = "immich";

      # Security settings
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ ];
      ProtectHome = true;
      NoNewPrivileges = true;

      # Timeout after 1 hour
      TimeoutStartSec = "1h";

      # Logging
      StandardOutput = "journal";
      StandardError = "journal";
    };
  };

  # Create the systemd timer for daily execution
  systemd.timers.immich-stacker = {
    description = "Daily Immich Stacker Timer";
    wantedBy = [ "timers.target" ];

    timerConfig = {
      # Run every day at 3 AM (after immich has had time to process)
      OnCalendar = "daily";
      # If the system was off, run as soon as possible
      Persistent = true;
      # Add some randomization to avoid issues if multiple systems run this
      RandomizedDelaySec = "30m";
    };

    # This links the timer to the service
    unitConfig = {
      Requires = "immich-stacker.service";
    };
  };

  # Create global commands to run immich-stacker manually
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "immich-stacker" ''
      if [ "$(id -u)" -ne 0 ]; then
          echo "This command requires root privileges. Use: sudo immich-stacker"
          exit 1
      fi

      echo "Starting manual immich-stacker..."
      systemctl start immich-stacker.service --no-block
      echo "immich-stacker started. Check status and progress with:"
      echo "  immich-stacker-status"
    '')

    (pkgs.writeShellScriptBin "immich-stacker-status" ''
      echo "=== Immich Stacker Status ==="
      echo

      # Show if service is currently running
      if systemctl is-active --quiet immich-stacker.service; then
          echo "🔄 Service is currently RUNNING"
      elif systemctl is-failed --quiet immich-stacker.service; then
          echo "❌ Service FAILED on last run"
      else
          echo "⭕ Service is not running"
      fi
      echo

      echo "Timer status:"
      systemctl status immich-stacker.timer --no-pager -l --lines=3
      echo

      echo "Next scheduled run:"
      systemctl list-timers immich-stacker.timer --no-pager
      echo

      echo "Recent log entries (last 20 lines):"
      journalctl -u immich-stacker.service -n 20 --no-pager
      echo

      echo "For live monitoring during stacker run:"
      echo "  journalctl -fu immich-stacker.service"
    '')
  ];

  # Enable the timer by default
  systemd.timers.immich-stacker.enable = true;
}
