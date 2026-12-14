{ config, pkgs, ... }:

{
  # The `ai` user owns every service under `/mnt/ssd0/ai/*` (ananke,
  # ComfyUI, paxcord, etc.). Those directories are traditionally
  # group-owned by `editabledata` with `g+w` so multiple services plus
  # human maintainers can read/write them; membership here is what
  # lets the `ai` user open files in them under its own systemd unit.
  #
  # If you add a new ai-service directory, run this on the filesystem
  # to match the convention (nix doesn't manage content outside the
  # store):
  #
  # ```sh
  # sudo chgrp -R editabledata <dir> && sudo chmod -R g+w <dir>
  # ```
  users.users.ai = {
    isNormalUser = true;
    # Keep the UID stable: rootless Podman services need to order themselves
    # after this user's systemd manager and runtime directory.
    uid = 1001;
    description = "AI Services User";
    home = "/home/ai";
    group = "ai";
    autoSubUidGidRange = true;
    linger = true;
    # Rootless Podman is run directly as this user; Docker socket access would
    # grant unrelated root-equivalent control over the host.
    extraGroups = [ "editabledata" ];
  };

  users.groups.ai = { };

  # The ai group exists only on this host, so mainUser's membership is
  # declared next to the group itself.
  users.users.${config.mainUser}.extraGroups = [ "ai" ];

  # Several rootless OCI units want this helper. Keep the successful
  # one-shot active so each container restart does not invoke loginctl again
  # and trip systemd's start-rate limiter.
  systemd.services.linger-users.serviceConfig.RemainAfterExit = true;
}
