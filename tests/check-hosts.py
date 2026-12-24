#!/usr/bin/env python3
"""Evaluate every machine's configuration, without building or activating it.

    uv run tests/check-hosts.py                   # every machine evaluates
    uv run tests/check-hosts.py --against main    # and compare with a revision
    uv run tests/check-hosts.py redline frame     # only these machines
    uv run tests/check-hosts.py --build           # build this machine's system

Each tree is copied to a temporary directory, where stubs replace the inputs that exist only on
the machines: the hardware configuration and redline's secrets. Equal derivations mean a change
cannot affect what a machine runs; `nix-diff` explains unequal ones.
"""

from __future__ import annotations

import argparse
import os
import shutil
import socket
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
STUBS = REPO / "tests/nix/stubs"
HARDWARE = "/etc/nixos/hardware-configuration.nix"
RELEASE = (REPO / "nixos-version").read_text().strip()
ARCHIVES = {
    "nixos-hardware": "https://github.com/NixOS/nixos-hardware/archive/master.tar.gz",
    "system-manager": f"https://github.com/numtide/system-manager/archive/release-{RELEASE}.tar.gz",
}


class CheckError(RuntimeError):
    pass


def run(argv: list[str], **kwargs) -> str:
    result = subprocess.run(argv, text=True, capture_output=True, **kwargs)
    if result.returncode:
        raise CheckError(f"{' '.join(argv)}\n{result.stderr.strip()[-4000:]}")
    return result.stdout.strip()


def is_steamos(tree: Path, host: str) -> bool:
    return (tree / host / "default.nix").is_file()


def hosts(tree: Path) -> list[str]:
    return sorted(path.parent.name for path in tree.glob("*/configuration.nix"))


def export(destination: Path, revision: str | None, *, stub: bool) -> Path:
    """Copy the working tree, or a revision, optionally with stubs for the machine-only inputs."""
    destination.mkdir()
    if revision is None:
        listed = ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
        for name in run(listed, cwd=REPO).split("\0"):
            source = REPO / name
            if source.is_file():
                (destination / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, destination / name, follow_symlinks=False)
    else:
        archive = destination.with_suffix(".tar")
        run(["git", "archive", "--output", str(archive), revision], cwd=REPO)
        run(["tar", "-xf", str(archive), "-C", str(destination)])
    for line in run(["git", "submodule", "status"], cwd=REPO).splitlines():
        path = line[1:].split()[1]
        shutil.copytree(
            REPO / path, destination / path, dirs_exist_ok=True, ignore=lambda *_: {".git"}
        )
    if not stub:
        return destination
    # On redline the copy holds the real secrets, possibly as links: never write through them.
    secrets = destination / "redline/secrets"
    if secrets.is_symlink():
        secrets.unlink()
    elif secrets.exists():
        shutil.rmtree(secrets)
    shutil.copytree(STUBS / "secrets", secrets)
    hardware = shutil.copy2(STUBS / "hardware-configuration.nix", destination)
    importers = [
        path
        for path in destination.rglob("*.nix")
        if not path.is_symlink() and HARDWARE in path.read_text()
    ]
    if not importers:
        raise CheckError(f"No module imports {HARDWARE}")
    for path in importers:
        path.write_text(path.read_text().replace(HARDWARE, str(hardware)))
    return destination


def instantiate(tree: Path, host: str, search_path: list[str]) -> str:
    if is_steamos(tree, host):
        expression = [str(tree / host)]
    else:
        expression = ["<nixpkgs/nixos>", "-A", "config.system.build.toplevel"]
    return run(
        ["nix-instantiate", *expression, *search_path],
        env={**os.environ, "NIXOS_CONFIG": str(tree / host / "configuration.nix")},
    ).splitlines()[-1]


def resolve_search_path() -> list[str]:
    nixpkgs = run(["nix-instantiate", "--find-file", "nixpkgs"])
    return [
        argument
        for name, location in {"nixpkgs": nixpkgs, "nixos": nixpkgs, **ARCHIVES}.items()
        for argument in ("-I", f"{name}={location}")
    ]


def check(names: list[str], against: str | None, jobs: int) -> bool:
    search_path = resolve_search_path()
    with tempfile.TemporaryDirectory(prefix="check-hosts-") as scratch:
        trees = [export(Path(scratch) / "after", None, stub=True)]
        if against is not None:
            trees.append(export(Path(scratch) / "before", against, stub=True))
        names = names or hosts(trees[0])
        passed = True
        with ThreadPoolExecutor(jobs) as pool:
            pending = {
                host: [pool.submit(instantiate, tree, host, search_path) for tree in trees]
                for host in names
            }
            for host, futures in pending.items():
                try:
                    derivations = [future.result() for future in futures]
                except CheckError as error:
                    print(f"{host}: failed\n{error}", file=sys.stderr)
                    passed = False
                    continue
                if len(set(derivations)) == 1:
                    print(f"{host}: {'unchanged' if against else 'evaluates'}", flush=True)
                else:
                    after, before = derivations
                    print(f"{host}: changed\n  nix-diff {before} {after}", flush=True)
    return passed


def build() -> bool:
    """Build this machine's system from its real hardware configuration and secrets."""
    with tempfile.TemporaryDirectory(prefix="check-hosts-") as scratch:
        tree = export(Path(scratch) / "after", None, stub=False)
        derivation = instantiate(tree, socket.gethostname(), resolve_search_path())
    return subprocess.run(["nix-store", "--realise", derivation]).returncode == 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("hosts", nargs="*", help="machines to evaluate (default: all)")
    parser.add_argument("--against", metavar="REV", help="compare derivations with this revision")
    parser.add_argument("--build", action="store_true", help="build this machine's system instead")
    parser.add_argument("--jobs", type=int, default=3, help="evaluations to run at once")
    args = parser.parse_args()
    if args.build and (args.hosts or args.against):
        parser.error("--build takes neither hosts nor --against")
    try:
        return 0 if (build() if args.build else check(args.hosts, args.against, args.jobs)) else 1
    except CheckError as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
