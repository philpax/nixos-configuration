{
  config,
  lib,
  pkgs,
  ...
}:

let
  images = config.ai.containerImages;
  inherit (config.services.ananke) user;
  account = config.users.users.${user};
  userManager = "user@${toString account.uid}.service";
in
{
  options.ai.containerImages = lib.mkOption {
    type = lib.types.listOf lib.types.raw;
    default = [ ];
    description = "Images, from ../lib/images.nix, that must exist before Ananke starts services from them.";
  };

  # Ordered before Ananke rather than required by it: a build that fails should leave Ananke running
  # its other services, with the affected ones failing to start and saying why.
  config.systemd.services.container-images = lib.mkIf (images != [ ]) {
    description = "Build the container images ananke serves with Podman";
    after = [
      "network-online.target"
      userManager
    ];
    wants = [
      "network-online.target"
      userManager
    ];
    requires = [ userManager ];
    wantedBy = [ "multi-user.target" ];
    before = [ "ananke.service" ];
    # The images land in the rootless store of the user Ananke runs as.
    environment.HOME = account.home;
    # Rootless Podman shells out to newuidmap/newgidmap, which only work as the setuid wrappers in
    # /run/wrappers/bin: the shadow package's own binaries lack the capabilities. `path` appends
    # /bin to each entry.
    path = [
      pkgs.podman
      pkgs.coreutils
      "/run/wrappers"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = user;
      # A cold run pulls multi-gigabyte bases and, for source images, compiles them.
      TimeoutStartSec = "3h";
    };
    script = ''
      set -euo pipefail
      export XDG_RUNTIME_DIR="/run/user/${toString account.uid}"
      ${lib.concatMapStringsSep "\n" (image: image.buildCommand) images}
    '';
  };
}
