# Steam Deck

The Deck is an x86_64 machine running SteamOS with Nix and system-manager. [common/steamos](../common/steamos/README.md) covers setup, updates, and removal.

- **Disk:** the first build needs about 25 GiB free in `/home`, plus room to compile Makima. The nightly upgrade runs only on mains power with at least 25 GiB free, and `nix-gc` deletes generations older than a week.
- **Game Mode:** the gamescope session and Steam look up programs in SteamOS's directories before Nix's. Desktop Mode puts Nix's first.
- **GTK settings:** KDE manages `settings.ini`, so sync leaves it alone.
- **Tailscale and Decky Loader** are installed outside this configuration. Tailscale's daemon comes from [deck-tailscale](https://github.com/tailscale-dev/deck-tailscale).
- **Syncthing** is off. To enable it, add the Deck's device ID and folders to `common/all/services/syncthing/topology.nix`, and set `philpax.syncthing.device`.
