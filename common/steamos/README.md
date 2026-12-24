# SteamOS machines

The [Steam Frame](../../frame/README.md) and [Steam Deck](../../steamdeck/README.md) run SteamOS with a multi-user Nix install and [system-manager](https://github.com/numtide/system-manager). They import the same shared layers as the NixOS machines, without their `nixos/` directories. This layer's `configuration.nix` provides the NixOS options that the rest of those layers need.

## Setup

From a checkout on the device, with `machine` set to `frame` or `steamdeck`:

```bash
sudo $machine/bootstrap.sh install
nix_channel=/nix/var/nix/profiles/default/bin/nix-channel
version=$(cat nixos-version)
sudo $nix_channel --add "https://nixos.org/channels/nixos-$version" nixos
sudo $nix_channel --add "https://github.com/numtide/system-manager/archive/release-$version.tar.gz" system-manager
sudo $nix_channel --update
./sync.sh $machine
$machine/rebuild.sh switch
```

Each machine's `bootstrap.sh` and `rebuild.sh` link to the scripts here. Bootstrap is idempotent. `sync.json` excludes dotfiles that would interfere with SteamOS.

nixpkgs and system-manager come from root's `nixos` and `system-manager` channels, which track the same release as the NixOS machines. The release is recorded in `nixos-version` at the repository root; the setup commands above and CI read it from there. system-manager's `release-YY.MM` branch must match `nixos-YY.MM`, and `main` matches `nixos-unstable`. `rebuild.sh` refuses to build until both channels exist. `./deploy.sh --channel nixos-YY.MM` switches both along with the other machines. A nightly `<machine>-upgrade` timer updates the channels and switches, as `system.autoUpgrade` does on NixOS.

For later changes, run sync and rebuild again. `rebuild.sh build` builds without activation. `bootstrap.sh check` diagnoses bootstrap problems; rerunning `install` repairs them.

## The store and SteamOS updates

SteamOS replaces the root filesystem during updates, so the store is kept in `/home`:

- Where SteamOS mounts `/nix` itself, as on the Deck, the store is in `/home/.steamos/offload/nix` and bootstrap leaves the root filesystem alone.
- Elsewhere, as on Frame, it is in `/home/nix`. Bootstrap installs the mount, and a boot service recreates the `/nix` mountpoint after an update. `sudo frame/bootstrap.sh simulate-update` tests that recovery on the next boot by removing the mountpoint as an update would.

Bootstrap's files are preserved through the update keep list, and a boot service reactivates system-manager. The user manager waits for activation, with a timeout so a failed activation does not prevent login.

SteamOS does not depend on Nix to boot. The login shell remains `/bin/bash`, so SSH remains usable if the store cannot mount.

## Differences from NixOS

- Interactive shells use fish without changing SteamOS's login shell. `ssh -t <user>@<machine> bash --noprofile` bypasses the fish handoff.
- The layer supplies user-unit and session-environment support that system-manager lacks. SteamOS retains ownership of accounts, the host compositor, and firewall rules. The `Unit userborn.service not found` activation message is harmless.
- Nix applications use nixpkgs Mesa through `/run/opengl-driver`; SteamOS's Mesa libraries are not compatible with them. On Frame, Vulkan may log a failed attempt to load the host driver before using Turnip.
- Nix applications with a desktop entry can be added to Steam. A script starts each one with Nix's `libGL` on the library path when Steam's overlay is present; see `programs/steam-overlay.nix`.

## Removal

```bash
sudo $machine/bootstrap.sh uninstall
```

Uninstall deactivates system-manager and removes the bootstrap configuration. It preserves the store unless given `--purge-store`.
