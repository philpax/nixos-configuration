_:

{
  philpax.samba.guestShares = {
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
