{ config, lib, ... }:

{
  # The shares live on ssd0 and the ZFS pool; the kill switch takes Samba down
  # with the drive (it also serves /storage shares — see nixos/ssd0.nix).
  philpax.samba.guestShares = lib.mkIf config.redline.ssd0.enable {
    inherit (import ../folders.nix)
      backup
      datasets
      documents
      downloads
      games
      installers
      music_inbox
      music
      photos
      videos
      written
      ;
  };
}
