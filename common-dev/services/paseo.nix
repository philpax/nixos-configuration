# Headless Paseo daemon for the shared dev layer. Every machine that imports
# common-dev/services gets it; a machine can opt out by setting
# services.paseo.enable = false.
#
# Makima (over ACP) is the primary agent. Claude Code is the bundled guest
# provider: it is enabled by default once the `claude` CLI is on the daemon's
# PATH (see common-dev/packages/development.nix) and the user has signed in.
#
# Clients connect over the tailnet only (see the firewall rules below); the
# upstream relay is off.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Built from upstream's flake, tracking the v0.21.2 release tag; bump `rev`
  # to update (git+https only resolves commits, not tag names).
  paseo = builtins.getFlake "git+https://github.com/getpaseo/paseo?rev=7e4d6e2d9e2320bdd338eb42cffa621b4f1844d8";
in
{
  imports = [ paseo.nixosModules.paseo ];

  services.paseo = {
    enable = lib.mkDefault true;

    # Run as the main user so spawned agents inherit the user's environment
    # (PATH, ~/.config/makima, ~/.claude) and state lives in ~/.paseo.
    user = config.mainUser;

    # Bind everywhere but let the firewall gate access (below); localhost
    # clients (CLI, SSH transport) keep working.
    listenAddress = "0.0.0.0";
    openFirewall = false;

    # Direct connections only; no app.paseo.sh relay.
    relay.enable = false;

    # DNS-rebinding protection: accept the machine's own hostname in the Host
    # header (e.g. http://mindgame:6767/), alongside localhost and IP literals
    # which are always allowed.
    hostnames = [ config.networking.hostName ];

    # Rendered to ~/.paseo/config.json on every service start. Runtime
    # mutations via `paseo daemon config set` are overwritten; manage these
    # keys here, not through the CLI.
    settings = {
      agents.providers.makima = {
        extends = "acp";
        label = "Makima";
        command = [
          "makima"
          "acp"
        ];
      };
      # Claude Code is the guest provider. The native-installer CLI lives in
      # ~/.local/bin, which is not in the daemon's systemd PATH, so point the
      # bundled provider at the symlink it maintains across updates.
      agents.providers.claude.command = [
        "${config.users.users.${config.mainUser}.home}/.local/bin/claude"
      ];
      features.webUi.enabled = true;
    };
  };

  # The user's ssh-agent (programs.ssh.startAgent) listens at
  # /run/user/<uid>/ssh-agent, but the uid is only assigned at activation
  # time, so the socket path cannot be rendered into the unit environment
  # declaratively. Wrap ExecStart to point agent processes at it for signing
  # commits and SSH pushes. Mirrors the upstream command, including the
  # --no-relay flag. Only reachable while the user's session is up.
  systemd.services.paseo.serviceConfig.ExecStart = lib.mkForce (
    pkgs.writeShellScript "paseo-server-with-agent" ''
      export SSH_AUTH_SOCK="/run/user/$(id -u)/ssh-agent"
      exec ${config.services.paseo.package}/bin/paseo-server \
        ${lib.optionalString (!config.services.paseo.relay.enable) "--no-relay"}
    ''
  );

  # Only the tailnet may reach the daemon port; the default firewall policy
  # drops inbound 6767 on every other interface.
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
}
