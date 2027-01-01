import sys
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path

import pytest

SCRIPT = (
    Path(__file__).resolve().parent.parent
    / "common/dev-desktop/dotfiles/.local/bin/umbriel-workspaces"
)


@pytest.fixture(scope="module")
def tool():
    loader = SourceFileLoader("umbriel_workspaces", str(SCRIPT))
    module = module_from_spec(spec_from_loader(loader.name, loader))
    # The script has no extension, so caching its bytecode would leave a file among the dotfiles.
    previous, sys.dont_write_bytecode = sys.dont_write_bytecode, True
    try:
        loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = previous
    return module


def workspace(name, index, *, named=True, output="DP-1"):
    return {"name": name, "index": index, "named": named, "output": output}


def test_saved_names_survive_a_round_trip(tool):
    entries = [("main", None), ('say "hi" \\ é', "Make Model 1")]
    assert list(tool.parse(tool.render(entries)).items()) == entries


def test_keys_the_tool_would_lose_are_refused(tool):
    with pytest.raises(tool.Failure, match="layout"):
        tool.parse('[[workspace]]\nname = "a"\nlayout.mode = "master"\n')


def test_live_order_is_saved_without_unnamed_workspaces(tool):
    live = [workspace("b", 2), workspace("3", 3, named=False), workspace("a", 1)]
    assert tool.entries_for(live, {"b": None}, {"DP-1": "Main"}) == [("a", None), ("b", None)]


def test_only_new_workspaces_are_pinned_to_the_current_output(tool):
    # An unplugged monitor's workspaces sit on another one, and must keep their home.
    live = [workspace("new", 1), workspace("visiting", 2), workspace("roaming", 3)]
    homes = {"visiting": "Side", "roaming": None}
    outputs = {"DP-1": "Main", "DP-2": "Other"}
    assert tool.entries_for(live, homes, outputs) == [
        ("new", "Main"),
        ("visiting", "Side"),
        ("roaming", None),
    ]


def steps(tool, names, name, index, *, visible):
    """Place a workspace among named ones that an empty one follows, as (action, position) pairs."""
    live = [workspace(other, at) for at, other in enumerate(names, 1)]
    live.append(workspace(str(len(names) + 1), len(names) + 1, named=False))
    live.append(workspace("elsewhere", 1, output="DP-2"))
    for entry in live:
        entry["active"] = entry["name"] in (visible, "elsewhere")
        entry["occupied"] = False
    target = next(entry for entry in live if entry["name"] == name)
    return [
        (step["action"].removeprefix("workspace-"), step.get("workspace"))
        for step in tool.steps_to_place(live, target, index)
    ]


def test_placing_returns_to_where_the_visible_workspace_ends_up(tool):
    down, up = ("move-down", None), ("move-up", None)
    assert steps(tool, "abcd", "a", 3, visible="b") == [("switch", 1), down, down, ("switch", 1)]
    assert steps(tool, "abcd", "d", 2, visible="b") == [("switch", 4), up, up, ("switch", 3)]
    assert steps(tool, "abcd", "c", 1, visible="d") == [("switch", 3), up, up, ("switch", 4)]


def test_placing_the_visible_workspace_stays_on_it(tool):
    assert steps(tool, "abc", "a", 2, visible="a") == [("switch", 1), ("move-down", None)]


def test_placing_stops_before_the_empty_workspace_at_the_end(tool):
    assert steps(tool, "abc", "b", 4, visible="c") == [
        ("switch", 2),
        ("move-down", None),
        ("switch", 2),
    ]


@pytest.mark.parametrize("machine", ["lookback", "mindgame", "paprika", "patlabor"])
def test_machines_declare_names_the_tool_can_edit(tool, machine):
    file = SCRIPT.parents[5] / machine / "dotfiles/.config/umbriel/workspaces.toml"
    text = file.read_text()
    assert tool.render(list(tool.parse(text).items())) == text
