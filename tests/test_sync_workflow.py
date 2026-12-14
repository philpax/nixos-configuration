from dataclasses import replace
from types import SimpleNamespace

import pytest

import sync_engine
import sync_workflow as workflow


def write(path, content="fixture"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    return path


@pytest.fixture
def tree(tmp_path):
    repo, home, system = tmp_path / "repo", tmp_path / "home", tmp_path / "system"
    home.mkdir()
    for layer in ("common/z", "common/a", "machine"):
        write(repo / layer / "configuration.nix")
        write(repo / layer / "dotfiles/.config/tool", layer)
    write(repo / "common/z/dotfiles/.agents/skills/shared/SKILL.md")
    write(repo / "common/z/dotfiles/.agents/skills/shared/.work-compatible")
    write(repo / "common/z/dotfiles/.agents/skills/work/SKILL.md")
    write(repo / "common/z/dotfiles/.agents/skills/work/.work-compatible")
    write(repo / "machine/dotfiles/.agents/skills/shared/SKILL.md")
    write(repo / "machine/dotfiles/.agents/skills/machine/SKILL.md")
    write(repo / "machine/dotfiles/.agents/skills/machine/.work-compatible")
    write(repo / "common/z/dotfiles/.claude-plugins/plugin/.claude-plugin/plugin.json", "{}")
    write(repo / "machine/dotfiles/.claude-plugins/plugin/.claude-plugin/plugin.json", "{}")
    write(repo / "common/z/dotfiles/.claude/CLAUDE.md")
    return repo, home, system


def test_optional_system_extension_preserves_identical_home_inventory(tree):
    repo, home, system = tree
    layers = ("common/z", "common/a", "machine")
    personal, overrides = workflow.collect_links(repo, home, layers)
    combined, combined_overrides = workflow.collect_links(repo, home, layers, nixos_root=system)
    assert {
        path: source for path, source in combined.items() if path.is_relative_to(home)
    } == personal
    assert combined_overrides == overrides
    assert {path: source for path, source in combined.items() if path.is_relative_to(system)} == {
        system / "configuration.nix": repo / "machine/configuration.nix"
    }
    assert personal[home / ".config/tool"] == repo / "machine/dotfiles/.config/tool"
    assert personal[home / ".claude/skills"] == home / ".agents/skills"
    assert (
        personal[home / ".local/share/claude-plugins/plugin"]
        == repo / "machine/dotfiles/.claude-plugins/plugin"
    )
    assert not any(
        path.name in {"SKILL.md", ".work-compatible", "plugin.json"} for path in personal
    )
    assert list(personal) == sorted(personal)


def test_ordered_layers_are_not_resorted_and_machine_is_applied_once(tree):
    repo, home, _ = tree
    links, overrides = workflow.collect_links(
        repo, home, ("machine", "common/z", "common/a", "machine")
    )
    tool_overrides = [item for item in overrides if item[0] == home / ".config/tool"]
    assert [(old.parts[-4], new.parts[-4]) for _, old, new in tool_overrides] == [
        ("z", "a"),
        ("a", "machine"),
    ]
    assert links[home / ".config/tool"] == repo / "machine/dotfiles/.config/tool"


def test_file_builder_strips_dotfiles_prefix(tree):
    repo, home, _ = tree
    links = dict(workflow.build_symlink_list(repo, home, "common/z"))
    assert links[home / ".config/tool"] == repo / "common/z/dotfiles/.config/tool"
    assert home / ".claude/CLAUDE.md" in links
    assert not any(".agents" in path.parts or ".claude-plugins" in path.parts for path in links)
    assert workflow.build_symlink_list(repo, home, "absent") == []


def test_directory_builders_are_sorted_and_skip_incomplete(tmp_path):
    source, target = tmp_path / "source", tmp_path / "target"
    for name in ("z", "a"):
        write(source / name / "SKILL.md")
    write(source / "incomplete/readme")
    builder = workflow.build_skill_symlinks
    assert builder(source, target) == [(target / name, source / name) for name in ("a", "z")]
    assert builder(source / "absent", target) == []


def test_layered_plugin_builder_requires_manifest(tmp_path):
    repo, target = tmp_path / "repo", tmp_path / "target"
    write(repo / "machine/dotfiles/.claude-plugins/plugin/.claude-plugin/plugin.json", "{}")
    write(repo / "machine/dotfiles/.claude-plugins/broken/readme")
    assert workflow.build_layered_plugin_symlinks(repo, target, "machine") == [
        (target / "plugin", repo / "machine/dotfiles/.claude-plugins/plugin")
    ]


@pytest.mark.parametrize("name", ["../machine", "/machine", "machine/child", "", "machine\x00"])
def test_selection_rejects_unsafe_names(tree, name):
    repo, home, _ = tree
    with pytest.raises(ValueError, match="Unsafe sync layer"):
        workflow.collect_links(repo, home, (name,))


def test_selection_accepts_targets_with_only_dotfiles_or_only_nix(tree):
    repo, home, _ = tree
    write(repo / "dotfile/dotfiles/.tool")
    write(repo / "bare/configuration.nix", "{}")
    links, _ = workflow.collect_links(repo, home, ("dotfile", "bare"))
    assert home / ".tool" in links
    with pytest.raises(ValueError, match="Unknown sync layer"):
        workflow.collect_links(repo, home, ("nope",))
    with pytest.raises(ValueError, match="at least one"):
        workflow.collect_links(repo, home, ())
    with pytest.raises(FileNotFoundError, match="Configuration file"):
        workflow.collect_links(repo, home, ("dotfile",), nixos_root=tree[2])
    with pytest.raises(ValueError, match="must not overlap"):
        workflow.collect_links(repo, home, ("machine",), nixos_root=home / "system")


def test_sources_are_canonical_and_cannot_escape_repo(tree, tmp_path):
    repo, home, _ = tree
    outside = write(tmp_path / "outside/SKILL.md").parent
    skill = repo / "machine/dotfiles/.agents/skills/escape"
    skill.symlink_to(outside, target_is_directory=True)
    with pytest.raises(ValueError, match="Source escapes repository"):
        workflow.collect_links(repo, home, ("machine",))
    skill.unlink()
    skill.symlink_to(repo / "common/z/dotfiles/.agents/skills/work", target_is_directory=True)
    alias = tmp_path / "repo-alias"
    alias.symlink_to(repo, target_is_directory=True)
    links, _ = workflow.collect_links(alias, home, ("machine",))
    assert links[home / ".agents/skills/escape"] == repo / "common/z/dotfiles/.agents/skills/work"
    assert all(
        source == source.resolve()
        for destination, source in links.items()
        if destination != home / ".claude/skills"
    )
    (repo / "layer-alias").symlink_to(repo / "machine", target_is_directory=True)
    with pytest.raises(ValueError, match="Unknown sync layer"):
        workflow.collect_links(repo, home, ("layer-alias",))


def operation(destination, source, action="create", conflict=None, protection=None, owned=False):
    return sync_engine.SyncOperation(destination, source, None, action, owned, protection, conflict)


def plan_for(tree, operations=(), **kwargs):
    repo, home, system = tree
    values = dict(
        target="machine",
        home=home,
        repo=repo,
        state_path=home / ".sync-state.json",
        layers=("common/z", "common/a", "machine"),
        exclusions=(),
        operations=tuple(operations),
        overrides=(),
        warnings=(),
        ownership={},
        state_bytes=None,
        roots=(home, system),
    )
    values.update(kwargs)
    return sync_engine.SyncPlan(**values)


def selected_plan(tree, *, system=False):
    repo, home, root = tree
    selected, overrides = workflow.collect_links(
        repo, home, ("common/z", "common/a", "machine"), nixos_root=root if system else None
    )
    return plan_for(
        tree, [operation(path, source) for path, source in selected.items()], overrides=overrides
    )


def test_view_has_legacy_categories_relative_paths_and_optional_system(tree):
    plan = selected_plan(tree)
    text = workflow.describe_sync_plan(plan)
    for title in (
        "Dotfiles",
        "Agent skills (personal)",
        "Claude Code personal wiring",
        "Claude Code skills (work)",
        "Claude Code plugins",
    ):
        assert title in text
    for group in ("agents-skills", "claude-skills", "claude-plugins", "machine"):
        assert f"  {group} (" in text
    assert "Imported layers: common/z common/a\n" in text
    assert "~/.config/tool [create]" in text
    assert "~/.claude/skills -> ~/.agents/skills [create]" in text
    assert "NixOS configuration" not in text
    assert "Layer overrides" in text
    assert str(plan.home) not in text and str(plan.repo) not in text
    assert "NixOS configuration" in workflow.describe_sync_plan(selected_plan(tree, system=True))
    kept = plan_for(tree, [replace(op, action="keep") for op in plan.operations])
    kept_text = workflow.describe_sync_plan(kept, full=True)
    assert "keep:" not in kept_text and "[keep]" not in kept_text
    assert "~/.config/tool\n" in kept_text


def test_exclusions_conflicts_stale_protection_and_overrides(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles/.config/tool"
    plan = plan_for(
        tree,
        [
            operation(home / ".secret", source, "protected", protection="exclusion"),
            operation(home / ".config/keep", source, "skip", "existing directory"),
            operation(home / ".config/backup", source, "backup", "unowned file"),
            operation(home / "unsafe/child", source, "skip", "redirected parent", "unsafe parent"),
            operation(home / ".old", None, "remove"),
            operation(home / ".old-modified", None, "skip", "stale object changed"),
        ],
        exclusions=(".secret", ".config/private"),
        warnings=(f"Preserve modified object: {home / '.changed'}",),
        overrides=((home / ".config/tool", repo / "common/a/dotfiles/.config/tool", source),),
    )
    text = workflow.describe_sync_plan(plan, footer=("Startup remains disabled.",), full=True)
    inventory, exclusions = text.split("Exclusions", 1)
    assert ".secret" not in inventory and ".config/private" not in inventory
    assert "~/.secret (protected: exclusion)" in exclusions
    assert "keep: existing directory (skipped; left untouched)" in text
    assert "backup: unowned file (back up and replace)" in text
    assert "protected: unsafe parent" in text
    assert "Stale symlinks to remove (1):\n  ~/.old" in text
    assert "~/.old-modified: stale object changed (skipped; left untouched)" in text
    assert "~/.config/tool: common/a -> machine" in text
    assert text.endswith("Startup remains disabled.")
    assert "~/.changed" in text
    assert str(home) not in text and str(repo) not in text


def test_default_view_lists_only_changes(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles/.config/tool"
    older = repo / "common/a/dotfiles/.config/tool"
    kept = operation(home / ".kept", source, "keep", owned=True)
    excluded = operation(home / ".secret", source, "protected", protection="exclusion")
    overrides = ((home / ".kept", older, source), (home / ".new", older, source))
    plan = plan_for(
        tree,
        [
            kept,
            excluded,
            operation(home / ".new", source),
            operation(home / ".old", None, "remove"),
        ],
        overrides=overrides,
    )
    text = workflow.describe_sync_plan(plan)
    assert "Dotfiles (1):" in text and "~/.new [create]" in text
    assert "Stale symlinks to remove (1):\n  ~/.old" in text
    assert "Layer overrides (1):\n  ~/.new: common/a -> machine" in text
    assert ".kept" not in text and ".secret" not in text
    assert "Not shown: 1 unchanged, 1 excluded (use --full to list)." in text
    assert "No link changes." not in text

    idle = workflow.describe_sync_plan(plan_for(tree, [kept, excluded], overrides=overrides))
    assert "No link changes." in idle and "Layer overrides" not in idle


def test_default_view_shows_matching_links_whose_ownership_is_unrecorded(tree):
    repo, home, _ = tree
    op = operation(home / ".tool", repo / "machine/dotfiles/.config/tool", "keep")
    text = workflow.describe_sync_plan(plan_for(tree, [op]))
    assert "~/.tool [adopt]" in text and "Not shown" not in text
    assert ".tool" not in workflow.describe_sync_plan(plan_for(tree, [replace(op, owned=True)]))


def test_describe_sync_plan_keeps_a_bare_home_leaf(tree):
    repo, home, _ = tree
    plan = plan_for(tree, [operation(home, None, "remove")])
    text = workflow.describe_sync_plan(plan)
    assert text.endswith("Stale symlinks to remove (1):\n  ~")


def test_describe_sync_plan_renders_shared_folders_as_subtrees(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles"
    plan = plan_for(
        tree,
        [
            operation(home / ".bashrc", source / ".bashrc"),
            operation(home / ".config/git/config", source / ".config/git/config"),
            operation(home / ".config/git/ignore", source / ".config/git/ignore"),
            operation(home / ".config/nvim/init.lua", source / ".config/nvim/init.lua"),
        ],
    )
    text = workflow.describe_sync_plan(plan)
    assert "~/.bashrc [create]" in text
    assert "~/.config (2):" in text
    assert "git (2):" in text
    assert "config [create]" in text
    assert "ignore [create]" in text
    assert "nvim/init.lua [create]" in text
    # Grouped children have their shared basepath stripped.
    assert "~/.config/git/config [create]" not in text


def test_describe_sync_plan_groups_a_folder_and_keeps_free_text_flat(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles"
    plan = plan_for(
        tree,
        [
            operation(home / ".config/keep", source, "skip", "existing directory"),
            operation(home / ".config/backup", source, "backup", "unowned file"),
        ],
        warnings=(f"Preserve modified object: {home / '.changed'}",),
    )
    text = workflow.describe_sync_plan(plan)
    assert "~/.config (2):" in text
    # Free-text warnings are never folded into a folder tree.
    assert "Preserve modified object: ~/.changed" in text


def test_describe_sync_plan_renders_ancestor_pair_flat(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles/.config/tool"
    plan = plan_for(
        tree,
        [
            operation(home / ".config", source),
            operation(home / ".config/tool", source),
        ],
    )
    text = workflow.describe_sync_plan(plan)
    # A folder listed alongside its own children falls back to flat, so the
    # ancestor entry is not collapsed away.
    assert "~/.config [create]" in text
    assert "~/.config/tool [create]" in text


def test_describe_sync_plan_groups_exclusions_under_shared_folder(tree):
    repo, home, _ = tree
    source = repo / "machine/dotfiles"
    plan = plan_for(
        tree,
        [
            operation(home / ".config/a", source, "protected", protection="exclusion"),
            operation(home / ".config/b", source, "protected", protection="exclusion"),
        ],
    )
    text = workflow.describe_sync_plan(plan, full=True)
    assert "Exclusions (2):" in text
    assert "~/.config (2):" in text
    assert "a (protected: exclusion)" in text
    assert "b (protected: exclusion)" in text


def test_describe_sync_plan_names_the_nixos_entry_point(tree):
    repo, _, system = tree
    entry = repo / "machine/configuration.nix"
    plan = plan_for(tree, [operation(system / "configuration.nix", entry)])
    text = workflow.describe_sync_plan(plan)
    assert "NixOS configuration" in text
    assert "NixOS/configuration.nix [create]" in text


def test_render_sync_result_groups_backups_sharing_a_directory(tree):
    repo, home, _ = tree
    plan = plan_for(tree)
    result = sync_engine.SyncResult(
        ownership={},
        backups=(home / ".config/a.backup", home / ".config/b.backup"),
        warnings=(),
    )
    text = workflow.render_sync_result(plan, result)
    assert "Backups (2):" in text
    assert "~/.config (2):" in text
    assert "a.backup" in text and "b.backup" in text


@pytest.mark.parametrize(
    "tty_enabled,no_color,enabled",
    [(False, False, False), (True, False, True), (True, True, False), (False, True, False)],
)
def test_colors_follow_stdout_tty_and_no_color(monkeypatch, tty_enabled, no_color, enabled):
    monkeypatch.setattr(workflow.sys.stdout, "isatty", lambda: tty_enabled)
    if no_color:
        monkeypatch.setenv("NO_COLOR", "")
    else:
        monkeypatch.delenv("NO_COLOR", raising=False)
    assert workflow._color_enabled() is enabled
    for formatter, code in (
        (workflow.bold, "1"),
        (workflow.green, "32"),
        (workflow.yellow, "33"),
        (workflow.red, "31"),
        (workflow.cyan, "36"),
        (workflow.dim, "2"),
    ):
        assert formatter("text") == (f"\033[{code}mtext\033[0m" if enabled else "text")


def test_confirmation_reads_a_line_when_not_a_tty(monkeypatch):
    monkeypatch.setattr(workflow.sys.stdin, "isatty", lambda: False)
    prompts = []
    monkeypatch.setattr("builtins.input", lambda prompt: prompts.append(prompt) or "yes")
    assert workflow.ask_confirmation("Proceed? ")
    assert prompts == ["Proceed? "]


@pytest.mark.parametrize("response,accepted", [("y", True), ("Y", True), ("n", False)])
def test_tty_confirmation_reads_single_key_and_restores_terminal(
    monkeypatch, capsys, response, accepted
):
    events = []
    stdin = SimpleNamespace(
        isatty=lambda: True,
        fileno=lambda: 7,
        read=lambda count: events.append(("read", count)) or response,
    )
    monkeypatch.setattr(workflow.sys, "stdin", stdin)
    monkeypatch.setattr(
        workflow.termios, "tcgetattr", lambda fd: events.append(("get", fd)) or "previous"
    )
    monkeypatch.setattr(workflow.tty, "setraw", lambda fd: events.append(("raw", fd)))
    monkeypatch.setattr(
        workflow.termios, "tcsetattr", lambda *args: events.append(("restore", *args))
    )
    assert workflow.ask_confirmation("Proceed? ") is accepted
    assert events.count(("read", 1)) == 1
    assert ("restore", 7, workflow.termios.TCSADRAIN, "previous") in events
    assert capsys.readouterr().out == "Proceed? \n"


def test_confirmation_does_not_swallow_input_errors_and_restores_tty(monkeypatch):
    def interrupted(*args):
        raise KeyboardInterrupt

    restored = []
    monkeypatch.setattr(
        workflow.sys,
        "stdin",
        SimpleNamespace(isatty=lambda: True, fileno=lambda: 9, read=interrupted),
    )
    monkeypatch.setattr(workflow.termios, "tcgetattr", lambda fd: "original")
    monkeypatch.setattr(workflow.tty, "setraw", lambda fd: None)
    monkeypatch.setattr(workflow.termios, "tcsetattr", lambda *args: restored.append(args))
    with pytest.raises(KeyboardInterrupt):
        workflow.ask_confirmation()
    assert restored == [(9, workflow.termios.TCSADRAIN, "original")]


def forbidden(*args, **kwargs):
    pytest.fail("Forbidden mutation, runner, or prompt reached")


def test_dry_run_renders_once_without_prompt_or_apply(tree, monkeypatch, capsys):
    events, plan = [], selected_plan(tree)
    monkeypatch.setattr(workflow, "ask_confirmation", forbidden)

    def planner():
        events.append("plan")
        return plan

    def describe(chosen):
        assert chosen is plan
        events.append("describe")
        return "shared view"

    assert (
        workflow.run_sync(planner=planner, applier=forbidden, dry_run=True, describe=describe) == 0
    )
    assert events == ["plan", "describe"]
    assert capsys.readouterr().out == "shared view\nDry-run: no changes made.\n"


def test_confirmation_follows_the_rendered_description_and_cancel_applies_nothing(
    tree, monkeypatch, capsys
):
    plan, seen = selected_plan(tree), []
    monkeypatch.setattr(
        workflow, "ask_confirmation", lambda: seen.append(capsys.readouterr().out) or False
    )
    assert workflow.run_sync(planner=lambda: plan, applier=forbidden, cancelled_status=0) == 0
    assert seen == [workflow.describe_sync_plan(plan) + "\n"]
    assert capsys.readouterr().out == "Operation cancelled.\n"


def test_replan_after_confirmation_applies_the_replanned_plan(tree, monkeypatch, capsys):
    plan = selected_plan(tree)
    plans, seen = [], []

    def planner():
        chosen = plan_for(tree, plan.operations, overrides=plan.overrides)
        plans.append(chosen)
        return chosen

    def apply(chosen):
        # The confirmed plan is replanned and checked before applying.
        assert chosen is plans[-1]
        assert chosen == plans[0]
        return sync_engine.SyncResult(
            ownership={str(op.destination): str(op.desired_source) for op in chosen.operations},
            warnings=(),
            backups=(),
        )

    def confirm():
        seen.append(capsys.readouterr().out)
        return True

    monkeypatch.setattr(workflow, "ask_confirmation", confirm)
    assert (
        workflow.run_sync(planner=planner, applier=apply, describe=lambda chosen: "same view") == 0
    )
    assert seen == ["same view\n"]
    assert len(plans) == 2
    assert capsys.readouterr().out.startswith("Sync result:")


@pytest.mark.parametrize("changed", ["action", "identity", "warning"])
def test_replan_refuses_changed_plan_without_apply(tree, monkeypatch, capsys, changed):
    first = plan_for(tree, [operation(tree[1] / "tool", tree[0] / "machine/configuration.nix")])
    if changed == "warning":
        second = replace(first, warnings=("new warning",))
    else:
        second = replace(
            first,
            operations=(
                replace(
                    first.operations[0],
                    **{changed: "skip" if changed == "action" else (123,)},
                ),
            ),
        )
    plans = iter((first, second))
    monkeypatch.setattr(workflow, "ask_confirmation", lambda: True)

    def reject(chosen):
        pytest.fail("changed plan was applied")

    assert workflow.run_sync(planner=lambda: next(plans), applier=reject) == 1
    assert capsys.readouterr().out.endswith(
        "Sync plan changed after confirmation; review a fresh dry-run.\n"
    )


def test_result_summary_uses_ownership_counters_backups_and_relative_warnings(tree):
    repo, home, _ = tree
    operations = [
        operation(home / name, repo / "machine/configuration.nix", action)
        for name, action in (
            ("new", "create"),
            ("updated", "replace"),
            ("kept", "keep"),
            ("missing", "create"),
            ("blocked", "skip"),
        )
    ]
    operations.append(operation(home / "old", None, "remove"))
    plan = plan_for(tree, operations)
    result = sync_engine.SyncResult(
        ownership={str(op.destination): str(op.desired_source) for op in operations[:3]},
        backups=(home / "updated.backup",),
        warnings=(f"Preserved {home / 'blocked'}",),
    )
    text = workflow.render_sync_result(plan, result)
    assert "1 created, 1 updated, 1 unchanged, 1 removed, 2 skipped, 1 backups." in text
    assert "~/updated.backup" in text and "Preserved ~/blocked" in text
    assert str(home) not in text


def test_incomplete_result_is_reported_as_partial(tree):
    plan = plan_for(tree)
    result = sync_engine.SyncResult(ownership={}, warnings=(), backups=(), complete=False)
    text = workflow.render_sync_result(plan, result)
    assert "0 created" in text and "Sync is partial" in text


def test_protected_conflict_reason_remains_visible(tree):
    repo, home, _ = tree
    plan = plan_for(
        tree,
        [
            operation(
                home / "protected",
                repo / "machine/configuration.nix",
                "protected",
                "user-owned file",
                "reserved",
            )
        ],
    )
    text = workflow.describe_sync_plan(plan)
    assert "Dotfiles" not in text
    assert "~/protected: user-owned file (protected: reserved; left untouched)" in text


def test_view_shortens_resolved_home_alias_without_changing_destinations(tree, tmp_path):
    repo, home, system = tree
    alias = tmp_path / "home-alias"
    alias.symlink_to(home, target_is_directory=True)
    plan = plan_for(
        (repo, alias, system),
        [operation(alias / "tool", repo / "machine/configuration.nix")],
        warnings=(f"Preserve {home / 'changed'}",),
    )
    text = workflow.describe_sync_plan(plan)
    assert "~/tool" in text and "Preserve ~/changed" in text
    assert str(alias) not in text and str(home) not in text
    assert plan.operations[0].destination == alias / "tool"


def test_result_does_not_report_preserved_stale_objects_as_removed(tree):
    repo, home, _ = tree
    stale = home / "stale"
    stale.symlink_to(repo / "missing")
    plan = plan_for(tree, [operation(stale, None, "remove")])
    result = sync_engine.SyncResult(ownership={}, backups=(), warnings=(f"Preserve {stale}",))
    text = workflow.render_sync_result(plan, result)
    assert "0 removed, 1 skipped" in text


def test_workflow_reports_errors_and_partial_result(tree, monkeypatch, capsys):
    plan = selected_plan(tree)
    monkeypatch.setattr(workflow, "ask_confirmation", lambda: True)

    def failing(*args):
        raise ValueError("fixture failure")

    assert workflow.run_sync(planner=failing, applier=lambda plan: None) == 1
    assert capsys.readouterr().out.endswith("Error: fixture failure\n")
    assert workflow.run_sync(planner=lambda: plan, applier=failing) == 1
    assert capsys.readouterr().out.endswith("Error: fixture failure\n")
    partial = sync_engine.SyncResult(ownership={}, warnings=(), backups=(), complete=False)
    assert workflow.run_sync(planner=lambda: plan, applier=lambda chosen: partial) == 1
