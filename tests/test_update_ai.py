"""Tests for update_ai.py — pure formatting, derivation consumption, and drift gate."""

from __future__ import annotations

import importlib.util
import re
from pathlib import Path

# update-ai.py is hyphenated (a CLI script name), so it is not importable as a
# normal module; load it from its path.
_spec = importlib.util.spec_from_file_location(
    "update_ai", Path(__file__).resolve().parents[1] / "update-ai.py"
)
update_ai = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(update_ai)


# A representative slice of `nix eval` output: one mindgame model (thinking) and
# the two redline models (no_reasoning, no max_output_tokens). Fields match the
# shape produced by anankeLib.mkClientModel.
def _providers():
    return [
        (
            "ananke-mindgame",
            {
                "display_name": "Custom (ananke-mindgame)",
                "api_key_env": "ANANKE_MINDGAME_API_KEY",
                "base_url": "http://mindgame:7070/v1",
                "models": [
                    {
                        "name": "qwen3.6-27b-ninfer-mtp3",
                        "context_window": 196608,
                        "supports_vision": False,
                        "class": "medium",
                        "reasoning": {"type": "thinking"},
                        "max_output_tokens": 32768,
                    },
                    {
                        "name": "muse-glimmer",
                        "context_window": 131072,
                        "supports_vision": True,
                        "class": "medium",
                        "reasoning": {"type": "none"},
                        "max_output_tokens": 32768,
                    },
                ],
            },
        ),
        (
            "ananke-redline",
            {
                "display_name": "Custom (ananke-redline)",
                "api_key_env": "ANANKE_REDLINE_API_KEY",
                "base_url": "http://redline:7070/v1",
                "models": [
                    {
                        "name": "qwen3.6-27b",
                        "context_window": 180000,
                        "supports_vision": True,
                        "class": "medium",
                        "reasoning": {"type": "none"},
                    },
                    {
                        "name": "gemma-4-31b-it-qat",
                        "context_window": 240000,
                        "supports_vision": True,
                        "class": "medium",
                        "reasoning": {"type": "none"},
                    },
                ],
            },
        ),
    ]


# Build the shared render context (mirrors update_ai.gather_context) and render a
# named template through the real loader, so tests exercise the same path the
# expander uses rather than bespoke per-format functions.


def _ctx(providers):
    return {
        "providers": providers,
        "maki_tier": update_ai.MAKI_TIER,
        "pt_class": update_ai.PT_CLASS,
        "pt_static_models": update_ai.PT_STATIC_MODELS,
        "ai_endpoint": "http://redline:7070/v1",
        "ai_default_model": update_ai.AI_DEFAULT_MODEL,
    }


def _render(name, providers):
    return update_ai._env.get_template(name).render(**_ctx(providers))


def _render_maki(providers):
    return _render(".config/makima/providers.toml.j2", providers)


def _render_pt(providers):
    return _render(".config/polytoken/config.yaml.j2", providers)


def _render_ai_defaults(providers):
    return _render(".config/fish/conf.d/ai-defaults.fish.j2", providers)


# ---------------------------------------------------------------------------
# makima template
# ---------------------------------------------------------------------------


class TestFmtMaki:
    def test_thinking_model_emits_supports_thinking(self):
        toml = _render_maki(_providers())
        block = toml.split("[[ananke-mindgame.models]]")[1].split("[[ananke-mindgame.models]]")[0]
        assert 'id = "qwen3.6-27b-ninfer-mtp3"' in block
        assert 'tier = "medium"' in block
        assert "context_window = 196608" in block
        assert "max_output_tokens = 32768" in block
        assert "supports_thinking = true" in block
        assert "supports_vision = false" in block

    def test_no_reasoning_model_omits_supports_thinking(self):
        toml = _render_maki(_providers())
        # muse-glimmer block (the second mindgame model)
        muse = toml.split('id = "muse-glimmer"')[1].split("[[ananke")[0]
        assert "supports_thinking" not in muse
        assert "supports_vision = true" in muse

    def test_redline_model_omits_max_output_tokens(self):
        toml = _render_maki(_providers())
        gemma = toml.split('id = "gemma-4-31b-it-qat"')[1].split("[[ananke")[0]
        assert "max_output_tokens" not in gemma
        assert "context_window = 240000" in gemma

    def test_provider_header(self):
        toml = _render_maki(_providers())
        assert '[ananke-mindgame]\ndisplay_name = "Custom (ananke-mindgame)"' in toml
        assert 'base_url = "http://mindgame:7070/v1"' in toml
        assert 'api_key_env = "ANANKE_MINDGAME_API_KEY"' in toml
        assert "discover_models = true" in toml

    def test_class_mapping(self):
        providers = [
            (
                "ananke-x",
                {
                    "display_name": "Custom (ananke-x)",
                    "api_key_env": "ANANKE_X_API_KEY",
                    "base_url": "http://x:7070/v1",
                    "models": [
                        {
                            "name": "big",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "large",
                            "reasoning": {"type": "none"},
                        },
                        {
                            "name": "mid",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "medium",
                            "reasoning": {"type": "none"},
                        },
                        {
                            "name": "smol",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "small",
                            "reasoning": {"type": "none"},
                        },
                    ],
                },
            ),
        ]
        toml = _render_maki(providers)
        assert 'tier = "strong"' in toml
        assert 'tier = "medium"' in toml
        assert 'tier = "weak"' in toml

    def test_trailing_newline_only(self):
        toml = _render_maki(_providers())
        assert toml == toml.rstrip("\n") + "\n"


# ---------------------------------------------------------------------------
# polytoken template
# ---------------------------------------------------------------------------


class TestFmtPolytoken:
    def test_defaults_are_static(self):
        # Defaults are hand-maintained in the template, not derived from models.
        yaml = _render_pt(_providers())
        assert "  full: umans/umans-deepseek-v4.1-flash(max)" in yaml
        assert "  mini: umans/umans-deepseek-v4.1-flash(high)" in yaml
        assert "  nano: umans/umans-deepseek-v4.1-flash(low)" in yaml

    def test_thinking_emits_can_disable(self):
        yaml = _render_pt(_providers())
        block = yaml.split("ananke-mindgame/qwen3.6-27b-ninfer-mtp3:")[1].split("ananke-mindgame/")[
            0
        ]
        assert "    reasoning:\n      type: thinking\n      can_disable: true" in block
        assert "    context_window: 196608" in block
        assert "    max_output_tokens_per_turn: 32768" in block
        assert "    supports_vision: false" in block
        assert "    class: mini" in block

    def test_no_reasoning_emits_no_reasoning(self):
        yaml = _render_pt(_providers())
        block = yaml.split("ananke-mindgame/muse-glimmer:")[1].split("ananke-mindgame/")[0]
        assert "    reasoning:\n      type: no_reasoning\n" in block
        assert "can_disable" not in block

    def test_static_synthetic_glm_model(self):
        yaml = _render_pt(_providers())
        block = yaml.split("synthetic/hf:zai-org/GLM-5.2:")[1].split("default_permission_matcher")[
            0
        ]
        assert "    provider_name: hf:zai-org/GLM-5.2" in block
        assert "    variant: other" in block
        assert "    class: full" in block
        assert "    provider: synthetic" in block
        assert "    reasoning:\n      type: no_reasoning\n" in block
        assert "    context_window: 512000" in block
        assert "    compaction_threshold: 0.8" in block

    def test_redline_omits_max_output_tokens(self):
        yaml = _render_pt(_providers())
        block = yaml.split("ananke-redline/gemma-4-31b-it-qat:")[1].split(
            "default_permission_matcher"
        )[0]
        assert "max_output_tokens_per_turn" not in block
        assert "    context_window: 240000" in block

    def test_can_disable_false(self):
        providers = [
            (
                "ananke-x",
                {
                    "display_name": "d",
                    "api_key_env": "E",
                    "base_url": "http://x:7070/v1",
                    "models": [
                        {
                            "name": "m",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "medium",
                            "reasoning": {"type": "thinking", "can_disable": False},
                        }
                    ],
                },
            ),
        ]
        yaml = _render_pt(providers)
        assert "      can_disable: false" in yaml

    def test_class_mapping(self):
        providers = [
            (
                "ananke-x",
                {
                    "display_name": "d",
                    "api_key_env": "E",
                    "base_url": "http://x:7070/v1",
                    "models": [
                        {
                            "name": "a",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "large",
                            "reasoning": {"type": "none"},
                        },
                        {
                            "name": "b",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "medium",
                            "reasoning": {"type": "none"},
                        },
                        {
                            "name": "c",
                            "context_window": 1,
                            "supports_vision": False,
                            "class": "small",
                            "reasoning": {"type": "none"},
                        },
                    ],
                },
            ),
        ]
        yaml = _render_pt(providers)
        assert "    class: full" in yaml
        assert "    class: mini" in yaml
        assert "    class: nano" in yaml


# ---------------------------------------------------------------------------
# ai-defaults fish template
# ---------------------------------------------------------------------------


class TestFmtAiDefaults:
    def test_endpoint_and_model(self):
        fish = _render_ai_defaults(_providers())
        assert "set -g AI_ENDPOINT 'http://redline:7070/v1'" in fish
        assert f"set -g AI_DEFAULT_MODEL '{update_ai.AI_DEFAULT_MODEL}'" in fish


# ---------------------------------------------------------------------------
# discover_templates — generic expander
# ---------------------------------------------------------------------------


class TestDiscoverTemplates:
    def test_finds_every_template(self):
        templates = update_ai.discover_templates()
        assert templates
        assert set(templates) == set(update_ai.TEMPLATE_ROOT.rglob("*.j2"))

    def test_output_path_mirrors_template_under_dotfiles(self):
        rendered = update_ai.render_all(_ctx(_providers()))
        expected = {
            update_ai.DOTFILES_ROOT / t.relative_to(update_ai.TEMPLATE_ROOT).with_suffix("")
            for t in update_ai.discover_templates()
        }
        assert set(rendered) == expected


# ---------------------------------------------------------------------------
# check_file — drift gate
# ---------------------------------------------------------------------------


class TestCheckFile:
    def test_matches(self, tmp_path):
        path = tmp_path / "f"
        path.write_text("hello\n")
        assert update_ai.check_file(path, "hello\n") is True

    def test_drift(self, tmp_path):
        path = tmp_path / "f"
        path.write_text("hello\n")
        assert update_ai.check_file(path, "world\n") is False

    def test_missing_file_drift(self, tmp_path):
        path = tmp_path / "missing"
        assert update_ai.check_file(path, "anything") is False


def test_polytoken_functions_name_models_the_config_has():
    config = (update_ai.DOTFILES_ROOT / ".config/polytoken/config.yaml").read_text()
    functions = update_ai.DOTFILES_ROOT / ".config/fish/functions"
    named = {
        model
        for path in functions.glob("polytoken-*.fish")
        for model in re.findall(r"ananke-[a-z]+/[^\s\"(]+", path.read_text())
    }
    assert named
    assert [model for model in sorted(named) if f"\n  {model}:\n" not in config] == []
