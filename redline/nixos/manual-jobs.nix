# Manual triggers for timer-driven jobs. Every entry in `redline.manualJobs`
# gets two commands: `<unit>` starts the service now (root), `<unit>-status`
# shows its last runs and where to watch it live.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.redline.manualJobs;

  startCommand =
    unit: title:
    pkgs.writeShellScriptBin unit ''
      if [ "$(id -u)" -ne 0 ]; then
          echo "This command requires root privileges. Use: sudo ${unit}"
          exit 1
      fi

      echo "Starting manual ${title}..."
      systemctl start ${unit}.service --no-block
      echo "${title} started. Check status and progress with:"
      echo "  ${unit}-status"
    '';

  statusCommand =
    unit: title:
    pkgs.writeShellScriptBin "${unit}-status" ''
      echo "=== ${title} Status ==="
      echo

      if systemctl is-active --quiet ${unit}.service; then
          echo "🔄 Service is currently RUNNING"
      elif systemctl is-failed --quiet ${unit}.service; then
          echo "❌ Service FAILED on last run"
      else
          echo "⭕ Service is not running"
      fi
      echo

      echo "Timer status:"
      systemctl status ${unit}.timer --no-pager -l --lines=3
      echo

      echo "Next scheduled run:"
      systemctl list-timers ${unit}.timer --no-pager
      echo

      echo "Recent log entries (last 20 lines):"
      journalctl -u ${unit}.service -n 20 --no-pager
      echo

      echo "For live monitoring:"
      echo "  journalctl -fu ${unit}.service"
    '';
in
{
  options.redline.manualJobs = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options.title = lib.mkOption {
          type = lib.types.str;
          description = "Human-readable job name, used in the generated commands' output.";
        };
      }
    );
    default = { };
    description = "Jobs to generate `<unit>` and `<unit>-status` commands for, by unit name.";
  };

  config.environment.systemPackages = lib.flatten (
    lib.mapAttrsToList (unit: job: [
      (startCommand unit job.title)
      (statusCommand unit job.title)
    ]) cfg
  );
}
