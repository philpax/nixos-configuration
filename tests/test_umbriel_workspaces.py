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


@pytest.mark.parametrize("machine", ["mindgame", "paprika", "patlabor"])
def test_machines_declare_names_the_tool_can_edit(tool, machine):
    file = SCRIPT.parents[5] / machine / "dotfiles/.config/umbriel/workspaces.toml"
    text = file.read_text()
    assert tool.render(list(tool.parse(text).items())) == text
