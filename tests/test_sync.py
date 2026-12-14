"""Sync CLI selection and shared planning/application wiring."""

from __future__ import annotations

import json
import os

import pytest
from helpers import read_manifest

import sync
import sync_workflow


def write(path, content="content"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    return path


@pytest.fixture
def tree(tmp_path, monkeypatch):
    repo, home, nixos = tmp_path / "repo", tmp_path / "home", tmp_path / "nixos"
    home.mkdir()
    nixos.mkdir()
    for name in ("common/all", "common/dev", "common/desktop", "aardvark", "redline"):
        imports = (
            "../common/all/configuration.nix ../common/dev/configuration.nix"
            if name == "aardvark"
            else "{}"
        )
        write(repo / name / "configuration.nix", imports)
        write(repo / name / "dotfiles/.tool", name)
    write(repo / "common/all/dotfiles/.gitconfig")
    write(repo / "common/dev/dotfiles/.agents/skills/alpha/SKILL.md")
    write(repo / "common/dev/dotfiles/.agents/skills/alpha/.work-compatible")
    write(repo / "common/dev/dotfiles/.claude-plugins/plugin/.claude-plugin/plugin.json", "{}")
    write(
        repo / "frame/sync.json",
        json.dumps({"exclusions": []}),
    )
    write(repo / "frame/dotfiles/.tool", "frame")
    write(
        repo / "frame/configuration.nix",
        "../common/all/configuration.nix ../common/dev/configuration.nix",
    )
    monkeypatch.setattr(sync, "TARGETS_ROOT", repo)
    monkeypatch.setattr(sync, "DOTFILES_TARGET", home)
    monkeypatch.setattr(sync, "NIXOS_TARGET", nixos)
    monkeypatch.setattr(sync, "STATE_FILE", repo / ".sync-state.json")
    monkeypatch.setattr(sync_workflow, "ask_confirmation", lambda input_fn=None: True)
    return repo, home, nixos


def main(monkeypatch, *arguments):
    monkeypatch.setattr(sync.sys, "argv", ["sync.py", *arguments])
    try:
        sync.main()
    except SystemExit as exc:
        return exc.code
    return 0


def forbid(*args, **kwargs):
    pytest.fail("Forbidden mutation, runner, or prompt reached")


@pytest.mark.parametrize(
    "content,expected",
    [
        ("../common/all/configuration.nix", ["common/all"]),
        (
            "../common/dev/configuration.nix ../common/all/configuration.nix",
            ["common/all", "common/dev"],
        ),
        ("../../common/ai-inference/lib/ananke.nix", []),
        ("./services/default.nix <nixos-hardware/lenovo> ../redline/x.nix", []),
        ("imports = [];", []),
        ("", []),
    ],
)
def test_parse_imported_layers(content, expected):
    assert sync.parse_imported_layers(content) == expected


def test_imports_include_transitive_submodules_and_deduplicate(tree):
    repo, _, _ = tree
    write(
        repo / "aardvark/programs/dev.nix",
        "../../common/desktop/configuration.nix ../common/all/configuration.nix",
    )
    assert sync.get_imported_layers(repo / "aardvark/configuration.nix") == [
        "common/all",
        "common/desktop",
        "common/dev",
    ]
    assert sync.get_imported_layers(repo / "absent/configuration.nix") == []


def test_discover_targets_and_modes(tree):
    repo, _, _ = tree
    write(repo / ".agents/not-a-target")
    write(repo / "stray.txt")
    (repo / "alias").symlink_to(repo / "aardvark", target_is_directory=True)
    write(repo / "lib/modules.nix")
    targets = set(sync.discover_targets())
    assert targets == {"common/all", "common/dev", "common/desktop", "aardvark", "redline", "frame"}
    listing = sync.list_available_targets()
    assert "aardvark (layers: common/all common/dev)" in listing
    assert "redline (no layers)" in listing
    assert "frame (home only; layers: common/all common/dev)" in listing
    assert sync.target_dir("aardvark") == repo / "aardvark"


def test_full_plan_uses_one_inventory_and_shared_renderer(tree):
    repo, home, nixos = tree
    plan = sync.plan_sync("aardvark")
    selected = dict(plan.symlinks)
    assert len(plan.symlinks) == len(selected)
    assert selected[home / ".tool"] == repo / "aardvark/dotfiles/.tool"
    assert selected[nixos / "configuration.nix"] == repo / "aardvark/configuration.nix"
    assert selected[home / ".claude/skills"] == home / ".agents/skills"
    assert (
        selected[home / ".claude-work/skills/alpha"]
        == repo / "common/dev/dotfiles/.agents/skills/alpha"
    )
    assert plan.roots == (nixos,)
    assert plan.layers == ("common/all", "common/dev", "aardvark")
    assert plan.state_path == repo / ".sync-state.json"
    assert "Imported layers: common/all common/dev" in sync.describe_sync_plan(plan)


def test_main_applies_shared_engine_without_sudo_on_writable_system_root(tree, monkeypatch, capsys):
    repo, home, nixos = tree
    monkeypatch.setattr(sync.sync_engine.subprocess, "run", forbid)
    assert main(monkeypatch, "aardvark") == 0
    assert (home / ".tool").readlink() == repo / "aardvark/dotfiles/.tool"
    assert (nixos / "configuration.nix").readlink() == repo / "aardvark/configuration.nix"
    assert (home / ".agents/skills/alpha").is_symlink()
    assert (home / ".claude/skills").readlink() == home / ".agents/skills"
    state = json.loads((repo / ".sync-state.json").read_text())
    assert state["schema_version"] == 2 and state["mode"] == "sync"
    assert state["roots"] == [str(nixos)] and state["target"] == "aardvark"
    assert read_manifest() == state["symlinks"]
    output = capsys.readouterr().out
    assert output.count("~/.tool [create]") == 1
    assert "Sync result:" in output
    assert "nixos-rebuild" not in output


def test_full_dry_run_never_writes_prompts_or_runs_commands(tree, monkeypatch, capsys):
    repo, home, nixos = tree
    monkeypatch.setattr(sync_workflow, "ask_confirmation", forbid)
    monkeypatch.setattr(sync.sync_engine, "apply_sync", forbid)
    monkeypatch.setattr(sync.sync_engine.subprocess, "run", forbid)
    assert main(monkeypatch, "aardvark", "--dry-run") == 0
    assert "Dry-run: no changes made." in capsys.readouterr().out
    assert not (repo / ".sync-state.json").exists()
    assert not (repo / ".sync-state.json.lock").exists()
    assert list(home.iterdir()) == [] and list(nixos.iterdir()) == []


def test_cancelled_sync_is_success_and_read_only(tree, monkeypatch, capsys):
    repo, home, nixos = tree
    monkeypatch.setattr(sync_workflow, "ask_confirmation", lambda input_fn=None: False)
    monkeypatch.setattr(sync.sync_engine, "apply_sync", forbid)
    assert main(monkeypatch, "aardvark") == 0
    assert "Operation cancelled." in capsys.readouterr().out
    assert not (repo / ".sync-state.json").exists()
    assert list(home.iterdir()) == [] and list(nixos.iterdir()) == []


@pytest.mark.parametrize("target", ["aardvark", "frame"])
def test_settled_sync_exits_without_prompting_or_writing(tree, monkeypatch, capsys, target):
    repo, home, _ = tree
    assert main(monkeypatch, target) == 0
    state = (
        repo / ".sync-state.json"
        if target == "aardvark"
        else home / ".local/state/nixos-configuration/sync-home.json"
    )
    before = state.read_bytes()
    capsys.readouterr()
    with monkeypatch.context() as patch:
        patch.setattr(sync_workflow, "ask_confirmation", forbid)
        patch.setattr(sync.sync_engine, "apply_sync", forbid)
        assert main(patch, target) == 0
    assert "Already in sync; nothing to do." in capsys.readouterr().out
    assert state.read_bytes() == before


@pytest.mark.parametrize(
    "disturbance", ["missing link", "conflict", "unrecorded", "target", "no state", "request"]
)
def test_unsettled_sync_still_asks(tree, monkeypatch, disturbance):
    repo, home, _ = tree
    assert main(monkeypatch, "aardvark") == 0
    assert sync.plan_sync("aardvark").settled
    state = repo / ".sync-state.json"
    record = json.loads(state.read_text())
    if disturbance in ("missing link", "conflict"):
        (home / ".tool").unlink()
        if disturbance == "conflict":
            write(home / ".tool", "mine")
    elif disturbance == "unrecorded":
        del record["symlinks"][str(home / ".tool")]
        state.write_text(json.dumps(record))
    elif disturbance == "target":
        state.write_text(json.dumps(record | {"target": "redline"}))
    elif disturbance == "no state":
        state.unlink()
    else:
        write(repo / ".sync-state.json.worker-request", "{}")
    asked = []
    monkeypatch.setattr(
        sync_workflow, "ask_confirmation", lambda input_fn=None: asked.append(True) and False
    )
    main(monkeypatch, "aardvark")
    assert asked == [True]


def test_machine_switch_replaces_owned_entrypoint_and_removes_owned_stale_links(tree, monkeypatch):
    repo, home, nixos = tree
    write(repo / "common/dev/dotfiles/.config/dev/config", "dev")
    assert main(monkeypatch, "aardvark") == 0
    write(repo / "redline/configuration.nix", "../common/all/configuration.nix")
    assert main(monkeypatch, "redline") == 0
    assert (nixos / "configuration.nix").readlink() == repo / "redline/configuration.nix"
    assert not (nixos / "aardvark").exists()
    assert not (nixos / "common/dev").exists()
    assert not (home / ".config/dev").exists()
    assert (home / ".gitconfig").readlink() == repo / "common/all/dotfiles/.gitconfig"
    assert (home / ".tool").readlink() == repo / "redline/dotfiles/.tool"


def test_init_state_records_all_layers_but_only_matching_existing_links(tree, monkeypatch, capsys):
    repo, home, nixos = tree
    desktop_source = write(repo / "common/desktop/dotfiles/.config/desktop")
    desktop = home / ".config/desktop"
    desktop.parent.mkdir()
    desktop.symlink_to(desktop_source)
    git = home / ".gitconfig"
    git.symlink_to(repo / "common/all/dotfiles/.gitconfig")
    modified = write(home / ".tool", "mine")
    missing = home / ".agents/skills/alpha"
    before = (desktop.lstat().st_ino, git.lstat().st_ino)
    monkeypatch.setattr(sync.sync_engine.subprocess, "run", forbid)
    assert main(monkeypatch, "redline", "--init-state") == 0
    assert read_manifest() == {
        str(desktop): str(desktop_source),
        str(git): str(repo / "common/all/dotfiles/.gitconfig"),
    }
    assert json.loads((repo / ".sync-state.json").read_text())["schema_version"] == 2
    assert before == (desktop.lstat().st_ino, git.lstat().st_ino)
    assert modified.read_text() == "mine" and not os.path.lexists(missing)
    assert "no symlinks are changed" in capsys.readouterr().out
    write(repo / "redline/configuration.nix", "../common/all/configuration.nix")
    assert main(monkeypatch, "redline", "--force") == 0
    assert not os.path.lexists(desktop)
    assert git.is_symlink()


def test_init_state_records_skills_wiring_and_work_only_when_matching(tree, monkeypatch):
    repo, home, _ = tree
    source = repo / "common/dev/dotfiles/.agents/skills/alpha"
    paths = (home / ".agents/skills/alpha", home / ".claude-work/skills/alpha")
    for destination in paths:
        destination.parent.mkdir(parents=True)
        destination.symlink_to(source, target_is_directory=True)
    wiring = home / ".claude/skills"
    wiring.parent.mkdir()
    wiring.symlink_to(home / ".agents/skills", target_is_directory=True)
    assert main(monkeypatch, "redline", "--init-state") == 0
    assert read_manifest() == {
        **{str(destination): str(source) for destination in paths},
        str(wiring): str(home / ".agents/skills"),
    }


def test_init_state_empty_home_writes_empty_ownership_only(tree, monkeypatch):
    repo, home, nixos = tree
    monkeypatch.setattr(sync.sync_engine.subprocess, "run", forbid)
    assert main(monkeypatch, "aardvark", "--init-state") == 0
    assert read_manifest() == {}
    assert list(home.iterdir()) == [] and list(nixos.iterdir()) == []
    assert (repo / ".sync-state.json").exists()


def test_init_state_rejects_dry_run(tree, monkeypatch):
    assert main(monkeypatch, "aardvark", "--init-state", "--dry-run") == 2
    assert not (tree[0] / ".sync-state.json").exists()


def test_init_state_requires_machine(tree, monkeypatch):
    assert main(monkeypatch, "--init-state") == 2


@pytest.mark.parametrize("target", ["missing", "../aardvark", "/aardvark"])
def test_unknown_or_unsafe_target_is_rejected_without_mutation(tree, monkeypatch, target):
    repo, home, nixos = tree
    assert main(monkeypatch, target) == 1
    assert not (repo / ".sync-state.json").exists()
    assert list(home.iterdir()) == [] and list(nixos.iterdir()) == []


def test_home_target_uses_shared_workflow_without_system_or_legacy_state(tree, monkeypatch, capsys):
    repo, home, nixos = tree
    monkeypatch.setattr(sync.sync_engine.subprocess, "run", forbid)
    assert main(monkeypatch, "frame") == 0
    assert (home / ".tool").readlink() == repo / "frame/dotfiles/.tool"
    assert not (repo / ".sync-state.json").exists()
    assert list(nixos.iterdir()) == []
    output = capsys.readouterr().out
    assert "Dotfiles (2):" in output and "Sync result:" in output
    assert "NixOS configuration" not in output


def test_mode_help_and_no_target_listing(tree, monkeypatch, capsys):
    assert main(monkeypatch, "--help") == 0
    help_text = capsys.readouterr().out
    assert "--dry-run" in help_text
    assert "Back up confirmed non-directory" in help_text
    assert main(monkeypatch) == 1
    output = capsys.readouterr().out
    assert "Available targets:" in output
    assert "frame (home only; layers: common/all common/dev)" in output
