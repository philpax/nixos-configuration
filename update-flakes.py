#!/usr/bin/env python3
"""Choose which pinned upstreams to update to the latest commit of their branch, or latest release.

The pins are the inputs of pins/, which lib/pins.nix reads. Needs `gh` (logged in) and `fzf`.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

PINS = Path(__file__).resolve().parent / "pins"

RELEASE = re.compile(r"https://github\.com/([^/]+)/([^/]+)/releases/download/([^/]+)/")

# Pins that need a commit with a prebuilt image, by the prefix of its tag.
IMAGES = {"ninfer-all": "cuda12.9-"}

# What an update leaves to do by hand.
NOTES = {
    "basalt": "check the roster's flags and measure its VRAM pledges again",
    "ninfer-all": "measure the roster's VRAM pledges again",
}


def find_pins() -> list[dict]:
    pins = []
    nodes = json.loads((PINS / "flake.lock").read_text())["nodes"]
    for name, node in nodes["root"]["inputs"].items():
        pin = dict(name=name, branch=nodes[node]["original"].get("ref"), **nodes[node]["locked"])
        if pin["type"] != "github":
            pin["owner"], pin["repo"], pin["tag"] = RELEASE.match(pin["url"]).groups()
        pins.append(pin)
    return pins


def fetch_latest(pins: list[dict]) -> None:
    """Add each pin's `date`, its `latest` commit, and what that is `from`."""
    query = ""
    for i, pin in enumerate(pins):
        query += f'r{i}: repository(owner: "{pin["owner"]}", name: "{pin["repo"]}") {{'
        if "tag" in pin:
            query += f"""
                pinned: release(tagName: "{pin["tag"]}") {{ tagCommit {{ oid committedDate }} }}
                latestRelease {{ tagName tagCommit {{ oid committedDate }} }}
            }}\n"""
            continue
        branch = f'ref(qualifiedName: "{pin["branch"]}")' if pin["branch"] else "defaultBranchRef"
        count = 100 if pin["name"] in IMAGES else 1
        query += f"""
            pinned: object(oid: "{pin["rev"]}") {{ ... on Commit {{ committedDate }} }}
            branch: {branch} {{
                name
                compare(headRef: "{pin["rev"]}") {{ behindBy }}
                target {{ ... on Commit {{
                    history(first: {count}) {{ nodes {{ oid committedDate }} }}
                }} }}
            }}
        }}\n"""
    command = ["gh", "api", "graphql", "-f", f"query={{ {query} }}"]
    result = subprocess.run(command, check=True, stdout=subprocess.PIPE)
    data = json.loads(result.stdout)["data"]
    for i, pin in enumerate(pins):
        pinned = data[f"r{i}"]["pinned"]
        if "tag" in pin:
            release = data[f"r{i}"]["latestRelease"]
            pin["rev"] = pinned["tagCommit"]["oid"]
            pin["date"] = pinned["tagCommit"]["committedDate"]
            pin["latest"], pin["from"] = release["tagCommit"], release["tagName"]
            continue
        branch = data[f"r{i}"]["branch"]
        commits = branch["target"]["history"]["nodes"]
        pin["date"] = pinned["committedDate"]
        pin["from"] = f"{branch['compare']['behindBy']} behind {branch['name']}"
        pin["latest"] = newest_with_image(pin, commits) if pin["name"] in IMAGES else commits[0]


def newest_with_image(pin: dict, commits: list[dict]) -> dict:
    # Not urllib: uv's Python does not find the system's certificates on NixOS.
    def curl(*arguments: str) -> str:
        command = ["curl", "-sS", "--max-time", "30", *arguments]
        return subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True).stdout

    repo = f"{pin['owner']}/{pin['repo']}".lower()
    token = json.loads(curl(f"https://ghcr.io/token?scope=repository:{repo}:pull"))["token"]
    head = ["--head", "-o", "/dev/null", "-w", "%{http_code}"]
    head += ["-H", f"Authorization: Bearer {token}"]
    head += ["-H", "Accept: application/vnd.oci.image.index.v1+json"]
    for commit in commits:
        tag = IMAGES[pin["name"]] + commit["oid"][:12]
        status = curl(*head, f"https://ghcr.io/v2/{repo}/manifests/{tag}")
        if status == "200":
            return commit
        if status != "404":
            sys.exit(f"ghcr.io answered {status} for {repo}:{tag}")
    return {"oid": pin["rev"], "committedDate": pin["date"]}


def describe(pin: dict) -> str:
    def commit(rev: str, date: str) -> str:
        return f"{rev[:8]} {datetime.fromisoformat(date).astimezone():%F %R}"

    status, latest = "up to date", pin["latest"]
    if pin["rev"] != latest["oid"]:
        status = f"-> {commit(latest['oid'], latest['committedDate'])}  ({pin['from']})"
    return f"{pin['name']:<19} {commit(pin['rev'], pin['date'])}  {status}"


def choose(pins: list[dict]) -> list[dict]:
    # fzf accepts the highlighted line when nothing is marked, so Enter has to check for that.
    enter = 'enter:transform:[ "$FZF_SELECT_COUNT" -gt 0 ] && echo accept || echo abort'
    result = subprocess.run(
        ["fzf", "--multi", "--reverse", "--delimiter=\t", "--with-nth=2", "--with-shell=sh -c"]
        + ["--header=Space: mark, Ctrl-A: mark all, Enter: update marked, Esc: cancel"]
        + ["--bind=space:toggle+down,ctrl-a:toggle-all", f"--bind={enter}"],
        input="\n".join(f"{i}\t{describe(pin)}" for i, pin in enumerate(pins)),
        stdout=subprocess.PIPE,
        text=True,
    )
    if result.returncode not in (0, 130):
        sys.exit(result.returncode)
    return [pins[int(line.split("\t")[0])] for line in result.stdout.splitlines()]


def update(pins: list[dict]) -> None:
    pins = [pin for pin in pins if pin["rev"] != pin["latest"]["oid"]]
    # Overriding an input locks the commit that the menu showed, and keeps the branch it follows. A
    # release asset has its version in the URL instead, so that changes in flake.nix.
    overrides = []
    for pin in pins:
        if "tag" in pin:
            old, new = (tag.rsplit("v", 1)[-1] for tag in (pin["tag"], pin["from"]))
            source = (PINS / "flake.nix").read_text()
            url = pin["url"].replace(old, new)
            (PINS / "flake.nix").write_text(source.replace(pin["url"], url))
            continue
        url = f"github:{pin['owner']}/{pin['repo']}/{pin['latest']['oid']}"
        overrides += ["--override-input", pin["name"], url]
    if pins:
        nix = ["nix", "--extra-experimental-features", "nix-command flakes"]
        subprocess.run([*nix, "flake", "lock", f"path:{PINS}", *overrides], check=True)
    for pin in pins:
        if note := NOTES.get(pin["name"]):
            print(f"{pin['name']}: {note}")


if __name__ == "__main__":
    pins = find_pins()
    fetch_latest(pins)
    update(choose(pins))
