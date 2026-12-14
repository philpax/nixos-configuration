#!/usr/bin/env python3
"""Select and confirm shared sync plans for NixOS and home-only targets."""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import replace
from pathlib import Path

import sync_engine
from sync_workflow import collect_links, describe_sync_plan, run_sync

REPO_DIR = Path(__file__).resolve().parent
TARGETS_ROOT = REPO_DIR
NIXOS_TARGET = Path("/etc/nixos")
DOTFILES_TARGET = Path.home()
STATE_FILE = REPO_DIR / ".sync-state.json"
LAYER_IMPORT_RE = re.compile(r"\.\./(common-[a-z-]+)")


def target_dir(name: str) -> Path:
    """Return the repository directory for a machine or shared layer."""
    return TARGETS_ROOT / name


def discover_targets() -> list[Path]:
    """Find target directories with Nix configuration, dotfiles, or sync metadata."""
    if not TARGETS_ROOT.is_dir():
        return []
    return sorted(
        directory
        for directory in TARGETS_ROOT.iterdir()
        if directory.is_dir()
        and not directory.is_symlink()
        and (
            (directory / "configuration.nix").is_file()
            or (directory / "dotfiles").is_dir()
            or (directory / "sync.json").is_file()
        )
    )


def parse_imported_layers(content: str) -> list[str]:
    """Extract sorted unique common-* layer names from Nix import paths."""
    return sorted(set(LAYER_IMPORT_RE.findall(content)))


def get_imported_layers(config_path: Path) -> list[str]:
    """Include common-* imports in the machine's configuration and Nix submodules."""
    if not config_path.is_file():
        return []
    layers: set[str] = set()
    for nix_file in config_path.parent.rglob("*.nix"):
        layers.update(parse_imported_layers(nix_file.read_text()))
    return sorted(layers)


def is_home_target(name: str) -> bool:
    """A target with sync.json syncs its home only; its system is not NixOS."""
    return bool(sync_engine.NAME_RE.fullmatch(name)) and (target_dir(name) / "sync.json").is_file()


def list_available_targets() -> list[str]:
    """List machine targets and their selection mode or imported layers."""
    if not TARGETS_ROOT.is_dir():
        print(f"  Error: targets directory not found at {TARGETS_ROOT}")
        return []
    targets = []
    for entry in discover_targets():
        if entry.name.startswith("common"):
            continue
        config = entry / "configuration.nix"
        notes = ["home only"] if is_home_target(entry.name) else []
        if config.is_file():
            layers = get_imported_layers(config)
            notes.append(f"layers: {' '.join(layers)}" if layers else "no layers")
        else:
            notes.append("no configuration.nix")
        targets.append(f"{entry.name} ({'; '.join(notes)})")
    return targets


def read_exclusions(target: str) -> tuple[str, ...]:
    """Return the home paths that a home-only target's sync.json keeps out of sync."""
    path = target_dir(target) / "sync.json"
    try:
        declaration = json.loads(path.read_text())
    except (ValueError, UnicodeDecodeError) as exc:
        raise ValueError(f"Malformed sync declaration: {path}") from exc
    if (
        not isinstance(declaration, dict)
        or set(declaration) != {"exclusions"}
        or not isinstance(declaration["exclusions"], list)
    ):
        raise ValueError(f"{path} must contain only a list of exclusions")
    return tuple(declaration["exclusions"])


def plan_sync(target: str, *, force=False, initialize=False) -> sync_engine.SyncPlan:
    if not isinstance(target, str) or not sync_engine.NAME_RE.fullmatch(target):
        raise ValueError(f"Unsafe sync target: {target!r}")
    home_only = is_home_target(target)
    shared = (
        [directory.name for directory in discover_targets() if directory.name.startswith("common-")]
        if initialize
        else get_imported_layers(target_dir(target) / "configuration.nix")
    )
    layers = (*shared, target)
    selected, overrides = collect_links(
        TARGETS_ROOT, DOTFILES_TARGET, layers, nixos_root=None if home_only else NIXOS_TARGET
    )
    plan = sync_engine.plan_links(
        target=target,
        home=DOTFILES_TARGET,
        repo=TARGETS_ROOT,
        selected=selected,
        state_path=None if home_only else STATE_FILE,
        layers=layers,
        exclusions=read_exclusions(target) if home_only else (),
        roots=() if home_only else (NIXOS_TARGET,),
        overrides=overrides,
        force=force,
    )
    if initialize:
        matching = tuple(op for op in plan.operations if op.action == "keep")
        plan = replace(
            plan,
            operations=matching,
            ownership={str(op.destination): str(op.desired_source) for op in matching},
        )
    return plan


def _init_state(target: str) -> int:
    """Record only validated existing links, without creating or removing links."""
    return run_sync(
        planner=lambda: plan_sync(target, initialize=True),
        applier=lambda plan: sync_engine.apply_sync(replace(plan, operations=()), confirmed=True),
        describe=lambda plan: describe_sync_plan(
            plan,
            full=True,
            footer=(
                "Initialize ownership of these existing matching symlinks only.",
                "Missing or conflicting paths are not recorded; no symlinks are changed.",
            ),
        ),
        cancelled_status=0,
    )


def main():
    parser = argparse.ArgumentParser(
        description="Sync dotfiles and NixOS configuration links for a target.",
        usage="%(prog)s <target> [--dry-run] [--full] [--force]",
    )
    parser.add_argument(
        "machine",
        nargs="?",
        metavar="target",
        help="NixOS machine, or a home-only target with sync.json",
    )
    parser.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="Back up confirmed non-directory conflicts before replacement",
    )
    parser.add_argument(
        "--init-state",
        action="store_true",
        help="Record existing matching symlinks from all common-* layers and the target; "
        "never change links",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Report selections and conflicts without writes/prompts",
    )
    parser.add_argument(
        "--full",
        action="store_true",
        help="List unchanged links and exclusions as well as changes",
    )
    args = parser.parse_args()
    if args.init_state and args.dry_run:
        parser.error("--init-state cannot be combined with --dry-run")
    if args.init_state and args.machine and is_home_target(args.machine):
        parser.error("--init-state applies only to NixOS targets")

    if args.init_state:
        if not args.machine:
            parser.error("--init-state requires a machine name")
        status = _init_state(args.machine)
    elif args.machine:
        status = run_sync(
            planner=lambda: plan_sync(args.machine, force=args.force),
            applier=lambda plan: sync_engine.apply_sync(plan, confirmed=True),
            dry_run=args.dry_run,
            describe=lambda plan: describe_sync_plan(plan, full=args.full),
            cancelled_status=0,
        )
    else:
        print(f"Usage: {sys.argv[0]} <target> [--dry-run] [--full] [--force]\n")
        print("Links the dotfiles of <target> and of the layers it imports, then links")
        print(f"{NIXOS_TARGET}/configuration.nix to")
        print(f"{TARGETS_ROOT}/<target>/configuration.nix. Targets with sync.json (frame)")
        print("change only home dotfiles. --dry-run reports changes without prompts or writes.\n")
        print("Available targets:")
        for target in list_available_targets():
            print(f"  {target}")
        status = 1
    if status:
        sys.exit(status)


if __name__ == "__main__":
    main()
