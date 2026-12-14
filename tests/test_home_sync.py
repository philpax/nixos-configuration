"""Home-only sync scenarios specific to targets with a sync.json declaration.

The shared planning and application rules are exercised in test_sync.py and
test_sync_engine.py; this file keeps what only a home-only target has.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import pytest
from helpers import read_manifest

import sync
import sync_engine
import sync_workflow

FRAME_EXCLUSIONS = tuple(
    json.loads((Path(__file__).resolve().parents[1] / "frame/sync.json").read_text())["exclusions"]
)


def put(path, text="fixture"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


@pytest.fixture
def tree(tmp_path):
    repo, home = tmp_path / "repo", tmp_path / "home"
    repo.mkdir()
    home.mkdir()
    layers = ("common/all", "common/dev", "common/desktop", "common/dev-desktop")
    for layer in layers:
        put(repo / layer / "configuration.nix", "{}")
        (repo / layer / "dotfiles").mkdir()
    put(
        repo / "frame/configuration.nix",
        "".join(f"../{layer}/configuration.nix\n" for layer in layers),
    )
    put(repo / "frame/sync.json", json.dumps({"exclusions": [*FRAME_EXCLUSIONS, ".excluded"]}))
    return repo, home


def plan(tree, target="frame"):
    repo, home = tree
    with pytest.MonkeyPatch.context() as patch:
        patch.setattr(sync, "TARGETS_ROOT", repo)
        patch.setattr(sync, "DOTFILES_TARGET", home)
        return sync.plan_sync(target)


def plan_with_state(tree, state_path):
    repo, home = tree
    return sync_engine.plan_links(
        target="frame",
        repo=repo,
        home=home,
        selected={},
        state_path=state_path,
        exclusions=(".excluded",),
    )


def write_state(tree, entries, **changes):
    repo, home = tree
    state = {
        "schema_version": 1,
        "mode": "home-only",
        "home": str(home.resolve()),
        "repo": str(repo.resolve()),
        "target": "frame",
        "symlinks": {str(k): str(v) for k, v in entries.items()},
    }
    state.update(changes)
    return put(home / ".local/state/nixos-configuration/sync-home.json", json.dumps(state))


def snapshot(root):
    result = {}
    for path in sorted(root.rglob("*")):
        rel = str(path.relative_to(root))
        info = path.lstat()
        result[rel] = (
            info.st_mode,
            os.readlink(path)
            if path.is_symlink()
            else path.read_bytes()
            if path.is_file()
            else None,
        )
    return result


def forbid(*args, **kwargs):
    pytest.fail("Forbidden mutation/runner/prompt reached")


def main_home(tree, monkeypatch, *arguments, confirm=True):
    repo, home = tree
    monkeypatch.setattr(sync, "TARGETS_ROOT", repo)
    monkeypatch.setattr(sync, "DOTFILES_TARGET", home)
    responder = confirm if callable(confirm) else lambda: confirm
    monkeypatch.setattr(sync_workflow, "ask_confirmation", responder)
    monkeypatch.setattr(sync, "_init_state", forbid)
    monkeypatch.setattr(sync_engine.subprocess, "Popen", forbid)
    monkeypatch.setattr(sync.sys, "argv", ["sync.py", "frame", *arguments])
    sync.main()


@pytest.mark.parametrize(
    "changes",
    [
        {"exclusions": ["../escape"]},
        {"exclusions": ["/absolute"]},
        {"exclusions": ["a/../b"]},
        {"exclusions": ["a//b"]},
        {"exclusions": [None]},
        {"exclusions": "nixos-clean.sh"},
        {"extra": True},
    ],
)
def test_home_target_validation(tree, changes):
    path = tree[0] / "frame/sync.json"
    selection = json.loads(path.read_text())
    selection.update(changes)
    path.write_text(json.dumps(selection))
    before = snapshot(tree[1])
    with pytest.raises(ValueError):
        plan(tree)
    assert snapshot(tree[1]) == before


@pytest.mark.parametrize("target", ["../frame", "/frame", "FRAME", "missing"])
def test_unsafe_or_unknown_home_target_is_rejected(tree, target):
    with pytest.raises(ValueError):
        plan(tree, target)


def test_home_sync_selection_and_overrides(tree, monkeypatch, capsys):
    repo, home = tree
    put(repo / "common/all/dotfiles/.config/tool", "all")
    put(repo / "common/dev-desktop/dotfiles/.config/tool", "desktop")
    winner = put(repo / "frame/dotfiles/.config/tool", "frame")
    key = put(repo / "frame/dotfiles/.ssh/key", "synthetic-key")
    put(repo / "frame/dotfiles/.excluded/child", "never")
    put(repo / "common/dev/dotfiles/.agents/skills/skill/SKILL.md")
    put(repo / "common/dev/dotfiles/.agents/skills/skill/.work-compatible")
    put(repo / "common/dev/dotfiles/.claude-plugins/plugin/.claude-plugin/plugin.json", "{}")
    proposal = plan(tree)
    assert proposal.layers[-1] == "frame"
    assert dict(proposal.symlinks)[home / ".config/tool"] == winner
    assert len([dest for dest, _ in proposal.symlinks if dest == home / ".config/tool"]) == 1
    assert len(proposal.overrides) == 2
    main_home(tree, monkeypatch)
    assert (home / ".config/tool").read_text() == "frame"
    assert (home / ".ssh/key").readlink() == key
    assert not (home / ".excluded").exists()
    assert (home / ".agents/skills/skill").is_symlink()
    assert (home / ".claude/skills").readlink() == home / ".agents/skills"
    assert (home / ".local/share/claude-plugins/plugin").is_symlink()
    assert "Layer overrides" in capsys.readouterr().out
    assert not (repo / ".sync-state.json").exists()


def test_frame_passive_desktop_selection(tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    proposal = plan((Path(__file__).resolve().parents[1], home))
    selected = {str(dest.relative_to(home)) for dest, _ in proposal.symlinks}
    assert selected
    for path in FRAME_EXCLUSIONS:
        assert not any(dest == path or dest.startswith(path + "/") for dest in selected)
    assert snapshot(home) == {}


@pytest.mark.parametrize("relative", FRAME_EXCLUSIONS)
def test_home_sync_protected_paths(tree, monkeypatch, relative):
    repo, home = tree
    source = put(repo / "common/all/dotfiles" / relative)
    destination = home / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.symlink_to(source)
    state = write_state(tree, {destination: source})
    # Protection applies to selected and stale destinations, even with force.
    main_home(tree, monkeypatch, "--force")
    assert destination.is_symlink()
    assert destination.readlink() == source
    assert str(destination) not in read_manifest(state)
    source.unlink()
    main_home(tree, monkeypatch)
    assert destination.is_symlink()


def test_home_exclusions_come_only_from_declaration_and_control_paths(tree):
    repo, home = tree
    declaration = repo / "frame/sync.json"
    selection = json.loads(declaration.read_text())
    selection["exclusions"] = []
    declaration.write_text(json.dumps(selection))
    sources = {
        home / relative: put(repo / "common/all/dotfiles" / relative)
        for relative in (".bashrc", ".config/mimeapps.list", "nixos-clean.sh")
    }
    proposal = plan(tree)
    assert dict(proposal.symlinks) == {
        **sources,
        home / ".claude/skills": home / ".agents/skills",
    }
    assert set(proposal.exclusions) == {
        ".local/state/nixos-configuration/sync-home.json" + suffix
        for suffix in ("", ".lock", ".worker-lock", ".worker-request")
    }
    selection["exclusions"] = ["nixos-clean.sh", "nixos-clean.sh"]
    declaration.write_text(json.dumps(selection))
    revised = plan(tree)
    assert (home / "nixos-clean.sh", sources[home / "nixos-clean.sh"]) not in revised.symlinks
    assert revised.exclusions.count("nixos-clean.sh") == 1
    assert (home / ".bashrc", sources[home / ".bashrc"]) in revised.symlinks
    assert snapshot(home) == {}


def test_work_account_follows_winning_skill_marker(tree):
    repo, home = tree
    base = put(repo / "common/dev/dotfiles/.agents/skills/skill/SKILL.md").parent
    put(base / ".work-compatible")
    override = put(repo / "frame/dotfiles/.agents/skills/skill/SKILL.md").parent
    proposal = plan(tree)
    assert dict(proposal.symlinks)[home / ".agents/skills/skill"] == override
    assert home / ".claude-work/skills/skill" not in dict(proposal.symlinks)
    put(override / ".work-compatible")
    assert dict(plan(tree).symlinks)[home / ".claude-work/skills/skill"] == override


def test_home_sync_state_isolation(tree):
    repo, home = tree
    put(
        repo / ".sync-state.json",
        json.dumps({"symlinks": {"/etc/nixos/configuration.nix": "poison"}}),
    )
    legacy = (repo / ".sync-state.json").read_bytes()
    sync_engine.apply_sync(plan(tree), confirmed=True)
    state_path = home / ".local/state/nixos-configuration/sync-home.json"
    full, _ = sync_engine.read_state(state_path, home=home, repo=repo)
    assert full["mode"] == "sync"
    assert full["schema_version"] == 2
    assert full["roots"] == []
    assert full["home"] == str(home)
    assert full["repo"] == str(repo)
    assert read_manifest(state_path) == full["symlinks"]
    assert (repo / ".sync-state.json").read_bytes() == legacy


def test_control_paths_cannot_occupy_protected_destinations(tree):
    for path in (".excluded", ".excluded/state.json", ".excluded/deep/sync.json"):
        with pytest.raises(ValueError, match="protected destinations"):
            plan_with_state(tree, tree[1] / path)
    assert snapshot(tree[1]) == {}


def test_home_dry_run_no_mutation(tree, monkeypatch, capsys):
    repo, home = tree
    put(repo / "common/all/dotfiles/.config/tool")
    put(home / ".config/tool", "conflict")
    before = snapshot(home)
    # The helper's confirmation sentinel fails the test if a dry-run prompts.
    main_home(tree, monkeypatch, "--dry-run", confirm=forbid)
    assert snapshot(home) == before
    assert "unowned or modified object" in capsys.readouterr().out
    assert not (home / ".local").exists()


def test_home_dry_run_existing_state_is_read_only(tree, monkeypatch):
    repo, home = tree
    source = put(repo / "stale")
    (home / "stale").symlink_to(source)
    write_state(tree, {home / "stale": source})
    before = snapshot(home)
    main_home(tree, monkeypatch, "--dry-run")
    assert snapshot(home) == before


def test_full_main_invalid_home_selection_writes_nothing(tree, monkeypatch):
    path = tree[0] / "frame/sync.json"
    path.write_text("{}")
    with pytest.raises(SystemExit) as exc:
        main_home(tree, monkeypatch)
    assert exc.value.code == 1
    assert snapshot(tree[1]) == {}


def test_home_init_state_rejected_before_mutation(tree, monkeypatch):
    with pytest.raises(SystemExit) as exc:
        main_home(tree, monkeypatch, "--init-state")
    assert exc.value.code == 2
    assert snapshot(tree[1]) == {}
