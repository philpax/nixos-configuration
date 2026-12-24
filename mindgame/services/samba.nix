{ config, ... }:

{
  philpax.samba.guestShares.Biome = "${config.users.users.${config.mainUser}.home}/work/owl/Biome";

  # The share is the main user's own checkout.
  services.samba.settings.global = {
    "force user" = config.mainUser;
    "force group" = "users";
  };
}
