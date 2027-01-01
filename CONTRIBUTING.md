# Contributing

Personal NixOS configuration with shared layers and dotfiles.

## Deployment

```bash
./sync.sh <machine>
sudo nixos-rebuild switch
```

Frame and the Steam Deck run SteamOS with Nix and system-manager rather than NixOS:

```bash
./sync.sh <machine>
<machine>/rebuild.sh switch
```

The device needs a one-time `sudo <machine>/bootstrap.sh install` first. See [common/steamos/README.md](common/steamos/README.md).

lookback is a phone that cannot build its own kernel. After a change to the `nixos-note8` pin, run `lookback/build.sh` on an x86_64 machine before the rebuild. See [lookback/README.md](lookback/README.md).

`--dry-run` is read-only. Sync lists only what would change, with `[adopt]` marking links that already match but whose ownership is not yet recorded; `--full` also lists unchanged links and exclusions. When the links and recorded state already match, it exits successfully without prompting or writing. Sync preserves unowned or modified objects and removes stale links only when they still match recorded ownership. `--force` backs up non-directory conflicts; directories are never recursively replaced. `--init-state` applies only to NixOS targets. Unresolved conflicts return a nonzero status.

`./deploy.sh [host...]` deploys every machine in sequence: it pulls `main` over SSH, syncs, and rebuilds, with the local machine last. It asks for the shared sudo password once and types it into sudo prompts, and auto-confirms sync unless `--confirm-sync` is given. Unreachable machines are skipped and reported as offline in the summary; any other failed step offers retry, a shell on the host, a forced sync, continue, skip host, or quit. `--build` builds instead of switching, but sync still applies. `--channel nixos-YY.MM` points root's `nixos` channel on every machine at that channel and updates it before rebuilding; on the SteamOS machines it also sets the `system-manager` channel to the matching branch. If the matching system-manager branch is unavailable, the deploy offers to skip those machines and deploy the remaining hosts. A skipped machine is reported as an unsuccessful deployment. Without it, machines keep their channels. jinroh and the SteamOS machines also update theirs nightly, through `system.autoUpgrade` and the `<machine>-upgrade` timers. `--status` reports each machine's channel, whether the running system matches it, the last switch, the last nightly upgrade, and failed units, without changing anything. Host users and rebuild commands live in `HOSTS` in `deploy.py`.

Machines last synced before the layers moved under `common/` need [MIGRATION.md](MIGRATION.md).

## Architecture

### Repository layout and layers

Each machine and each shared layer under `common/` has the same structure:

| Path | Contents |
| --- | --- |
| `configuration.nix` | Entry point: imports, identity, and settings |
| `programs/`, `services/` | Modules, imported automatically |
| `nixos/` | Modules that only NixOS can evaluate, imported automatically there |
| `packages/` | Package functions and lists, imported where they are used |
| `dotfiles/` | Files linked into the home directory |

`lib/modules.nix` does the automatic imports, so a new module only needs to be in the right directory. It takes `.nix` files directly inside those directories; a module's own support files go in a subdirectory or beside it under another extension.

| Layer | Contents |
| --- | --- |
| `common/all` | Users, SSH, shell, Helix, base packages, locale, NVIDIA defaults |
| `common/ai-inference` | Serving models: Ananke, llama.cpp, container images |
| `common/ai-use` | Using models: Makima, Paseo, Polytoken, Claude Code, skills and plugins |
| `common/desktop` | Fonts, audio, desktop applications |
| `common/dev` | Development tools and Docker |
| `common/dev-desktop` | Umbriel, the Noctalia shell and greeter, terminals, Steam and Wine |
| `common/steamos` | SteamOS machines: NixOS options, bootstrap, and rebuild |

The SteamOS machines import the same layers as the NixOS machines. system-manager is not NixOS, so they skip the `nixos/` directories. `common/steamos` implements the NixOS options that the remaining modules use; anything it does not declare fails their evaluation rather than being ignored. Put a setting in `nixos/` only when SteamOS cannot use it. These machines build against root's `nixos` and `system-manager` channels, set to the same release.

A machine gets the dotfiles of the layers it imports, and its own override them. Sync finds those imports by their text, so write them as `../common/<layer>/configuration.nix`. Nix resolves `/etc/nixos/configuration.nix` back into the checkout, so it is the only link there. A machine with a `sync.json`, such as Frame, is not NixOS: only its home is synced, without the paths the file excludes.

Modules must use `config.mainUser` and `config.users.users.${config.mainUser}.home` rather than hardcoded user names or home paths.

Syncthing membership is declared in `common/all/services/syncthing/topology.nix`. Machines select `philpax.syncthing.device` and supply their folder paths. A null device ID marks an unprovisioned peer, excluded until the generated ID is recorded.

The desktop is the Umbriel compositor with the Noctalia shell. A machine changes the shared configuration of either in a `machine.toml` beside it, under its own `dotfiles/.config/umbriel/` and `dotfiles/.config/noctalia/`: its monitors and wallpapers, and whether it suspends when idle. `umbriel-workspaces` names and reorders workspaces and rewrites the machine's `workspaces.toml`, so changed names appear as uncommitted edits. A Noctalia plugin in `dotfiles/.local/share/noctalia/plugins/bar` draws the bar. Frame nests the same desktop in SteamOS's session.

### Dotfiles and sync

`sync.py` selects a machine's layers, destinations, and exclusions; `sync_workflow.py` collects the links and handles display and confirmation; `sync_engine.py` handles ownership, state, and mutations.

NixOS records ownership in repository `.sync-state.json`; home-only sync uses `~/.local/state/nixos-configuration/sync-home.json`. Sudo is requested only after a permitted non-home write fails for lack of permission. Home and state writes never elevate. Do not delete lock or request files to bypass a stalled worker, or use independent manifests to manage overlapping destinations.

### Skills and plugins

Skills live in `<layer>/dotfiles/.agents/skills/`. Sync links them into `~/.agents/skills` and points `~/.claude/skills` there. A `.work-compatible` marker also enables a skill under `~/.claude-work/skills`.

Claude Code plugins live in `<layer>/dotfiles/.claude-plugins/` and sync to `~/.local/share/claude-plugins/`. Fish sets `CLAUDE_CODE_PLUGIN_DIRS` for personal and work accounts. The `deep-plan` plugin provides `/deep-plan` and `/facet`; prompts live under `prompts/`, with a repository override at `.claude/plan-spec.md`.

From a plugin directory:

```bash
claude plugin validate .
claude plugin test .
tsc -p .
```

Type checking requires the API types generated when Claude Code loads the plugin.

## Development

Python dependencies are pinned in `uv.lock`; tests and support live in `tests/`.

```bash
uv run ruff check
uv run ruff format --check
uv run pytest -v
```

Use `uv run ruff format` to format changes.

`./lint-nix.sh` checks the Nix files with `nixfmt`, `deadnix`, and `statix`; `./lint-nix.sh --fix` corrects them.

CI runs all of these, and evaluates every machine against the release recorded in `nixos-version`. Update that file when switching channels; Frame's bootstrap commands follow it too. Evaluation must not build anything, so import Nix code from the `inputs` of `lib/pins.nix` rather than from a fetcher in `pkgs`.

Do not stage, commit, or deploy without operator consent.

`uv run update-ai.py` regenerates provider configs from the Ananke definitions in `mindgame/services/ananke.nix` and `redline/services/ananke.nix`. Run it before syncing model changes; `--check` detects drift.

### Pinned upstreams

Pin a GitHub repository by adding it to `pins/flake.nix` with the branch to follow; `pins/flake.lock` holds the commit. `lib/pins.nix` gives modules a flake's outputs, a source tree, or a `fetchFromGitHub` of it.

`./update-flakes.py` lists every pin with its current and latest commits, and updates the ones you mark. Run `uv run tests/check-hosts.py` afterwards.

Avoid hashes that an update would have to change as well: use `importCargoLock` for Rust, and upstream's own flake where it maintains them.

### Checking machine configurations

`tests/check-hosts.py` evaluates every machine, including Frame, from any of them. Stubs under `tests/nix/stubs/` replace the hardware configuration and redline's secrets, which exist only on the machines.

```bash
uv run tests/check-hosts.py                  # every machine evaluates
uv run tests/check-hosts.py --against main   # which machines a change affects
uv run tests/check-hosts.py --build          # build this machine's system without activating it
```

A machine reported as `unchanged` has the same system derivation as the revision, so the change cannot affect it. For a changed one, the printed `nix-diff` command shows what differs. A new host-only input needs a stub there before the machine evaluates.
