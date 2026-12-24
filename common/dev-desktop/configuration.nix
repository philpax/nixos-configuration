# Applications for the niri desktop and SteamOS's Desktop Mode. The niri session itself is in nixos/,
# because SteamOS has its own session and Frame nests niri in it. Both use the panels in programs/
# and packages/session.nix.
{ _class, ... }:
{
  imports = import ../../lib/modules.nix _class ./. ++ [ ./base/applications.nix ];
}
