{ config, ... }:

let
  src = import ./lib/books-source.nix;
in
{
  fileSystems.${src.mountPoint} = {
    device = "//${src.smbHost}/${src.smbShare}";
    fsType = "cifs";
    options = [
      "guest"
      "ro"
      "uid=${toString config.users.users.${config.mainUser}.uid}"
      "gid=${toString config.users.groups.users.gid}"
      "iocharset=utf8"
      "vers=3.0"
      "noauto"
      "x-systemd.automount"
      "x-systemd.idle-timeout=60"
      "x-systemd.mount-timeout=15s"
    ];
  };
}
