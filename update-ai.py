#!/usr/bin/env python3
"""Regenerate makima and Polytoken provider configs from the ananke Nix configs.

The ananke service definitions are the source of truth for which models are
served and at what context length. Each machine's ananke module exposes
``config.ai.ananke.clientModels`` — the subset of models flagged for client
exposure, with ``context_window`` and ``supports_vision`` derived from the
runtime config (see ``anankeLib.mkClientModel``). This script evals that option
for each machine, then templates the two consumer config files in full so any
manual drift surfaces as a diff on the next run.

Sources:
  mindgame/services/ananke.nix   -> ananke-mindgame provider
  redline/services/ananke.nix    -> ananke-redline provider

Each template in common/ai-use/templates/ renders to the same path under
common/ai-use/dotfiles/. Templates live apart so that sync does not link them into homes.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

from jinja2 import Environment, FileSystemLoader

REPO_DIR = Path(__file__).resolve().parent

# Machines to evaluate, in canonical provider/model output order.
MACHINES = ["mindgame", "redline"]

# Our canonical model classes, mapped to each consumer's vocabulary. These two
# tables are the only place makima/Polytoken tier vocabulary lives, so a rename on
# either consumer's side is a one-line change here rather than a Nix sweep.
MAKI_TIER = {"large": "strong", "medium": "medium", "small": "weak"}
PT_CLASS = {"large": "full", "medium": "mini", "small": "nano"}

# What the `ai` and `aicmd` shell functions use unless told otherwise. This is not redline's
# resident model, which its other services default to.
AI_DEFAULTS_MACHINE = "redline"
AI_DEFAULT_MODEL = "qwen4-35b-a3b-iq3s-dflash2-c1-1m"

# Static services that are not hosted by ananke. These are kept here rather
# than in the generated YAML so `update-ai.py --check` continues to detect
# drift while the model's upstream/provider metadata remains explicit.
PT_STATIC_MODELS = [
    {
        "id": "synthetic/hf:zai-org/GLM-5.2",
        "provider_name": "hf:zai-org/GLM-5.2",
        "variant": "other",
        "class": "full",
        "provider": "synthetic",
        "reasoning": {"type": "no_reasoning"},
        "context_window": 512000,
        "compaction_threshold": 0.8,
    },
    {
        "id": "synthetic/hf:zai-org/GLM-5.3-Flash",
        "provider_name": "hf:zai-org/GLM-5.3-Flash",
        "variant": "other",
        "class": "full",
        "provider": "synthetic",
        "reasoning": {"type": "no_reasoning"},
        "context_window": 512000,
        "supports_vision": True,
    },
]

TEMPLATE_ROOT = REPO_DIR / "common/ai-use/templates"
DOTFILES_ROOT = REPO_DIR / "common/ai-use/dotfiles"

_env = Environment(
    loader=FileSystemLoader(TEMPLATE_ROOT),
    trim_blocks=True,
    lstrip_blocks=True,
    keep_trailing_newline=False,
)


def eval_machine(machine: str) -> dict:
    """Eval ``config.ai.ananke.clientModels`` (and the openai port) for a machine.

    Returns ``{"models": [...], "port": int}``. Uses a thin ``nix eval`` shim
    that imports the machine's ``configuration.nix`` and reads only the
    ``ai.ananke`` options, so the full machine config evaluates but no system
    closure is built.
    """
    expr = (
        "let np = import <nixpkgs> {}; "
        f"c = (np.nixos {{ imports = [ ./{machine}/configuration.nix ]; }}).config; "
        "in { models = c.ai.ananke.clientModels; port = c.ai.ananke.openaiPort; }"
    )
    result = subprocess.run(
        ["nix", "eval", "--json", "--impure", "--expr", expr],
        cwd=REPO_DIR,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(f"nix eval failed for {machine}:\n{result.stderr.strip()}")
    return json.loads(result.stdout)


def build_providers(machine_data: dict[str, dict]) -> list[tuple[str, dict]]:
    """Assemble per-provider info from evaluated machine data, in output order."""
    providers: list[tuple[str, dict]] = []
    for machine in MACHINES:
        data = machine_data[machine]
        provider_name = f"ananke-{machine}"
        providers.append(
            (
                provider_name,
                {
                    "display_name": f"Custom ({provider_name})",
                    "api_key_env": f"ANANKE_{machine.upper()}_API_KEY",
                    "base_url": f"http://{machine}:{data['port']}/v1",
                    "models": data["models"],
                },
            )
        )
    return providers


def gather_context() -> dict:
    """Gather every template's inputs into one shared context.

    ``providers`` comes from the ananke Nix eval; ``maki_tier`` and ``pt_class``
    map our canonical classes to each consumer's vocabulary. Polytoken's
    ``defaults`` map is hand-maintained in the template, not derived here.
    """
    machine_data = {machine: eval_machine(machine) for machine in MACHINES}
    providers = build_providers(machine_data)
    ai = machine_data[AI_DEFAULTS_MACHINE]
    if AI_DEFAULT_MODEL not in {model["name"] for model in ai["models"]}:
        raise SystemExit(f"{AI_DEFAULTS_MACHINE} does not serve AI_DEFAULT_MODEL")
    return {
        "providers": providers,
        "maki_tier": MAKI_TIER,
        "pt_class": PT_CLASS,
        "pt_static_models": PT_STATIC_MODELS,
        "ai_endpoint": f"http://{AI_DEFAULTS_MACHINE}:{ai['port']}/v1",
        "ai_default_model": AI_DEFAULT_MODEL,
    }


def discover_templates() -> list[Path]:
    """Find every `*.j2` template under TEMPLATE_ROOT."""
    return sorted(TEMPLATE_ROOT.rglob("*.j2"))


def render_all(context: dict) -> dict[Path, str]:
    """Render every template to its mirrored path under dotfiles/."""
    rendered: dict[Path, str] = {}
    for template in discover_templates():
        rel = template.relative_to(TEMPLATE_ROOT)
        output = DOTFILES_ROOT / rel.with_suffix("")
        rendered[output] = _env.get_template(str(rel)).render(**context)
    return rendered


def write_file(path: Path, content: str) -> bool:
    """Write content if it differs from the file on disk. Returns True if changed."""
    existing = path.read_text() if path.exists() else None
    if existing == content:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    return True


def check_file(path: Path, content: str) -> bool:
    """Return True if content matches the file on disk (drift gate)."""
    existing = path.read_text() if path.exists() else None
    return existing == content


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="exit non-zero if generated content differs from the files on disk",
    )
    args = parser.parse_args()

    generated = render_all(gather_context())

    if args.check:
        drifted = [path for path, content in generated.items() if not check_file(path, content)]
        if drifted:
            for path in drifted:
                print(f"drift detected: {path}", file=sys.stderr)
            return 1
        return 0

    changed = False
    for path, content in generated.items():
        if write_file(path, content):
            print(f"updated {path.relative_to(REPO_DIR)}")
            changed = True
    if not changed:
        print("already up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
