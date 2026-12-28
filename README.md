# NixOS configuration

Personal machine configurations with shared packages and dotfiles.

```bash
./sync.sh <machine>
sudo nixos-rebuild switch
```

The [Steam Frame](frame/README.md) and [Steam Deck](steamdeck/README.md) run SteamOS, so `<machine>/rebuild.sh switch` takes the place of `nixos-rebuild`. The [Galaxy Note 8](lookback/README.md) runs NixOS, but another machine builds its kernel.

`./sync.sh <machine> --dry-run` previews changes without writes. Sync preserves files it does not own or that were modified; `--force` backs up the conflicting ones first.

## Scripts

| Script | Purpose |
| --- | --- |
| `sync.sh` / `sync.py` | Sync a machine's configuration and dotfiles. |
| `slurp.py` | Move a live file or directory into a target's `dotfiles/` and symlink it back. |
| `update-ai.py` | Regenerate Makima and Polytoken provider configs from the Ananke model definitions. Run `uv run update-ai.py` before syncing changed models; `--check` checks for drift. |

See [CONTRIBUTING.md](CONTRIBUTING.md) for repository conventions, tests, and build-only verification.
