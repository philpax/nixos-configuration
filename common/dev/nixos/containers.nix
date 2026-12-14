_:

{
  # Vite dev server
  networking.firewall.allowedTCPPorts = [ 5173 ];

  # The native engine: declarative workloads and Ananke's containers run under it.
  virtualisation.podman = {
    enable = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  # A root-only Docker socket for compatibility workflows:
  # enableOnBoot keeps it off the boot path (the socket may still start it on
  # demand), and listenOptions pins the socket-only listener rather than
  # trusting nixpkgs' default to stay that way.
  virtualisation.docker = {
    enable = true;
    enableOnBoot = false;
    listenOptions = [ "/run/docker.sock" ];
    daemon.settings.live-restore = true;
  };
}
