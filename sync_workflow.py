"""Shared link selection, plan display, and confirmed sync workflow.

Callers supply destinations, planning, mutation, and any lock they require. This
module does not choose ownership, privilege, or generated-file policies.
"""

from __future__ import annotations

import os
import re
import sys
import termios
import tty
from collections import defaultdict
from collections.abc import Mapping
from contextlib import nullcontext
from dataclasses import dataclass, fields, is_dataclass
from pathlib import Path

from sync_engine import NAME_RE

AGENTS_SKILLS_SUBPATH = Path(".agents/skills")
CLAUDE_PLUGINS_SUBPATH = Path(".claude-plugins")
WORK_COMPATIBLE_MARKER = ".work-compatible"
CONFIRM_PROMPT = "Are these changes OK? (y/n) "


def _color_enabled() -> bool:
    return sys.stdout.isatty() and "NO_COLOR" not in os.environ


def _wrap(code: str, text: str) -> str:
    return f"\033[{code}m{text}\033[0m" if _color_enabled() else text


def bold(text: str) -> str:
    return _wrap("1", text)


def green(text: str) -> str:
    return _wrap("32", text)


def yellow(text: str) -> str:
    return _wrap("33", text)


def red(text: str) -> str:
    return _wrap("31", text)


def cyan(text: str) -> str:
    return _wrap("36", text)


def dim(text: str) -> str:
    return _wrap("2", text)


def _machine_last(folder_name, allowed_layers):
    return [*dict.fromkeys(layer for layer in allowed_layers if layer != folder_name), folder_name]


def build_symlink_list(
    targets_root: Path,
    target_dir: Path,
    folder_name: str,
    strip_layer_prefix: bool = False,
) -> list[tuple[Path, Path]]:
    """Collect one layer's files, optionally from its dotfiles directory."""
    if not targets_root.is_dir():
        raise FileNotFoundError(f"Source directory not found: {targets_root}")
    selected = {}
    source_dir = targets_root / folder_name
    if strip_layer_prefix:
        source_dir /= "dotfiles"
    if source_dir.is_dir():
        for source in sorted(source_dir.rglob("*")):
            if source.is_symlink() or not source.is_file():
                continue
            relative = source.relative_to(source_dir)
            if not strip_layer_prefix:
                if "dotfiles" in relative.parts:
                    continue
                relative = Path(folder_name) / relative
            elif relative.parts[0].startswith(".agents") or relative.parts[0] == str(
                CLAUDE_PLUGINS_SUBPATH
            ):
                # Skills and plugins are linked as whole directories below.
                continue
            selected[target_dir / relative] = source
    return sorted(selected.items())


def _directory_links(source_dir, target_dir, marker):
    if not source_dir.is_dir():
        return []
    return [
        (target_dir / entry.name, entry)
        for entry in sorted(source_dir.iterdir())
        if entry.is_dir() and (entry / marker).is_file()
    ]


def build_skill_symlinks(source_dir: Path, target_dir: Path) -> list[tuple[Path, Path]]:
    """Link each immediate directory containing SKILL.md as one skill."""
    return _directory_links(source_dir, target_dir, "SKILL.md")


def build_layered_plugin_symlinks(
    targets_root: Path, target_dir: Path, folder_name: str
) -> list[tuple[Path, Path]]:
    return _directory_links(
        targets_root / folder_name / "dotfiles" / CLAUDE_PLUGINS_SUBPATH,
        target_dir,
        ".claude-plugin/plugin.json",
    )


def _absolute_root(path):
    return Path(os.path.abspath(Path(path).expanduser()))


def _validate_layer(repo, name):
    if not isinstance(name, str) or not NAME_RE.fullmatch(name):
        raise ValueError(f"Unsafe sync layer name: {name!r}")
    folder = repo / name
    if (
        folder.is_symlink()
        or not folder.is_dir()
        or not any(
            (folder / entry).is_dir() if entry == "dotfiles" else (folder / entry).is_file()
            for entry in ("configuration.nix", "dotfiles", "sync.json")
        )
    ):
        raise ValueError(f"Unknown sync layer: {name}")


def collect_links(
    repo: Path, home: Path, layers: tuple[str, ...], *, nixos_root: Path | None = None
) -> tuple[dict[Path, Path], tuple[tuple[Path, Path, Path], ...]]:
    """Select one inventory; optional system destinations only extend it.

    Layers are ordered, with the target last. Repeated layers are applied once;
    the last layer always wins. Sources are canonical repository paths, except
    for the personal Claude Code link to the selected home's agents skill tree.
    """
    repo = Path(repo).expanduser().resolve()
    home = _absolute_root(home)
    if not repo.is_dir():
        raise FileNotFoundError(f"Source directory not found: {repo}")
    if not layers:
        raise ValueError("Sync requires at least one layer (the target)")
    for layer in layers:
        _validate_layer(repo, layer)
    layers = _machine_last(layers[-1], layers[:-1])
    system = _absolute_root(nixos_root) if nixos_root is not None else None
    if system is not None and (system.is_relative_to(home) or home.is_relative_to(system)):
        raise ValueError("Home and system destinations must not overlap")
    selected: dict[Path, Path] = {}
    overrides = []

    def add(destination, source, *, wiring=False):
        source = source if wiring else source.resolve()
        if not wiring and not source.is_relative_to(repo):
            raise ValueError(f"Source escapes repository: {source}")
        if destination in selected and selected[destination] != source:
            overrides.append((destination, selected[destination], source))
        selected[destination] = source

    for layer in layers:
        for destination, source in build_symlink_list(repo, home, layer, True):
            add(destination, source)
        for destination, source in build_skill_symlinks(
            repo / layer / "dotfiles" / AGENTS_SKILLS_SUBPATH, home / AGENTS_SKILLS_SUBPATH
        ):
            add(destination, source)
        for destination, source in build_layered_plugin_symlinks(
            repo, home / ".local/share/claude-plugins", layer
        ):
            add(destination, source)
        if system is not None:
            for destination, source in build_symlink_list(repo, system, layer):
                add(destination, source)

    # Opt-in follows the winning personal skill, never a shadowed shared skill.
    for destination, source in tuple(selected.items()):
        if (
            destination.parent == home / AGENTS_SKILLS_SUBPATH
            and (source / WORK_COMPATIBLE_MARKER).is_file()
        ):
            add(home / ".claude-work/skills" / destination.name, source)
    add(home / ".claude/skills", home / AGENTS_SKILLS_SUBPATH, wiring=True)
    if system is not None:
        entry = repo / layers[-1] / "configuration.nix"
        if not entry.is_file():
            raise FileNotFoundError(f"Configuration file not found: {entry}")
        add(system / "configuration.nix", entry)
    return dict(sorted(selected.items())), tuple(overrides)


@dataclass(frozen=True)
class Section:
    """One optional group of display items, rendered like the link inventory."""

    title: str
    items: tuple[str, ...]
    group: str | None = None


def _get(value, name, default=None):
    return value.get(name, default) if isinstance(value, Mapping) else getattr(value, name, default)


def _roots(plan):
    roots = _get(plan, "roots", ())
    if isinstance(roots, Mapping):
        roots = roots.values()
    elif isinstance(roots, (str, Path)):
        roots = (roots,)
    return tuple(Path(root) for root in roots if root is not None)


def _system_root(plan, destination):
    home = Path(_get(plan, "home"))
    return next(
        (root for root in _roots(plan) if root != home and destination.is_relative_to(root)), None
    )


def _display_path(path, plan):
    path, home, repo = Path(path), Path(_get(plan, "home")), Path(_get(plan, "repo"))
    if path == home:
        return "~"
    if path.is_relative_to(home):
        return f"~/{path.relative_to(home)}"
    system = _system_root(plan, path)
    if system is not None:
        return f"NixOS/{path.relative_to(system)}"
    if path.is_relative_to(repo):
        return str(path.relative_to(repo))
    return str(path)


def _shorten_text(text, plan):
    text = str(text)
    home = Path(_get(plan, "home"))
    home_aliases = [home]
    # Planning may preserve a lexical home path while diagnostics resolve it.
    # Shortening both spellings is display-only; destinations remain untouched.
    resolved_home = home.resolve()
    if resolved_home != home:
        home_aliases.append(resolved_home)
    # Replace complete path prefixes, not similarly named neighbouring homes.
    for root, replacement in (
        (Path(_get(plan, "repo")), ""),
        *((alias, "~/") for alias in home_aliases),
    ):
        text = text.replace(str(root) + "/", replacement)
        text = re.sub(re.escape(str(root)) + r"(?=$|[\s,;:)])", replacement.rstrip("/"), text)
    for root in _roots(plan):
        if root != Path(_get(plan, "home")):
            text = text.replace(str(root) + "/", "NixOS/")
    return text


def _source_layer(source, plan):
    if source is not None:
        source, repo = Path(source), Path(_get(plan, "repo"))
        if source.is_relative_to(repo) and source != repo:
            return source.relative_to(repo).parts[0]
    return str(_get(plan, "target"))


def _category(op, plan):
    destination, home = Path(_get(op, "destination")), Path(_get(plan, "home"))
    if _system_root(plan, destination) is not None:
        return "NixOS configuration", _source_layer(_get(op, "desired_source"), plan)
    for subpath, title, group in (
        (".agents/skills", "Agent skills (personal)", "agents-skills"),
        (".claude/skills", "Claude Code personal wiring", "claude-skills"),
        (".claude-work/skills", "Claude Code skills (work)", "agents-skills"),
        (".local/share/claude-plugins", "Claude Code plugins", "claude-plugins"),
    ):
        if destination.is_relative_to(home / subpath):
            return title, group
    return "Dotfiles", _source_layer(_get(op, "desired_source"), plan)


def _excluded(op, plan):
    if _get(op, "action") in {"protected", "excluded"}:
        return True
    destination, home = Path(_get(op, "destination")), Path(_get(plan, "home"))
    if not destination.is_relative_to(home):
        return False
    relative = destination.relative_to(home)
    return any(
        relative.is_relative_to(Path(exclusion)) or Path(exclusion).is_relative_to(relative)
        for exclusion in _get(plan, "exclusions", ())
    )


_ACTION_NOTES = {
    "keep": "",
    "unchanged": "",
    "create": " [create]",
    "replace": " [update]",
    "update": " [update]",
    "backup": " [back up and replace]",
    "skip": " [skipped]",
}
_ADOPT_NOTE = " [adopt]"
# Distinct trailing annotations an item can carry, longest first so a shorter
# note is never mistaken for the tail of a longer one.
_KNOWN_NOTES = tuple(
    sorted({_ADOPT_NOTE, *filter(None, _ACTION_NOTES.values())}, key=len, reverse=True)
)


def _split_display(item):
    """Split a rendered item into its path and trailing annotation, if any.

    Inventory items end in an action note, exclusions in `` (protected: ...)``,
    and conflicts/overrides in ``: reason``. The annotation keeps its separator
    so the leaf can be reassembled verbatim after tree grouping. When both an
    exclusion and a conflict marker are present, the earliest one wins so a
    ``path: reason (protected: ...)`` conflict is not cut at the wrong marker.
    """
    for note in _KNOWN_NOTES:
        if item.endswith(note):
            return item[: -len(note)], note
    best = None
    for separator in (" (protected: ", ": "):
        idx = item.find(separator)
        if idx != -1 and (best is None or idx < best[0]):
            best = (idx, separator)
    if best is not None:
        idx, separator = best
        return item[:idx], item[idx:]
    return item, ""


def _treeable(items):
    """True when items can be shown as a folder tree.

    Requires plain, whitespace-free paths with no wiring arrow, unique
    destinations, and no path nested inside another. Anything else (free text,
    duplicates, ancestor/descendant pairs) renders flat so no entry is ever
    collapsed away.
    """
    paths = []
    for item in items:
        path = _split_display(item)[0]
        if " -> " in path or re.search(r"\s", path):
            return False
        paths.append(path)
    if len(set(paths)) != len(paths):
        return False
    for path in paths:
        boundary = path + "/"
        if any(other != path and other.startswith(boundary) for other in paths):
            return False
    return True


def _tree_lines(items, indent):
    """Render display paths as nested folder subtrees, one folder per level.

    A folder becomes a ``name (count):`` node only when it holds more than one
    child; a single-child folder collapses into its child's path. The leading
    ``~`` is a pass-through prefix, never a node of its own.
    """
    root = {"children": {}, "note": None}
    for item in items:
        path, note = _split_display(item)
        parts = path.split("/")
        node = root
        for depth, part in enumerate(parts):
            node = node["children"].setdefault(part, {"children": {}, "note": None})
            if depth == len(parts) - 1:
                node["note"] = note
    lines = []

    def emit(node, ind, segments):
        kids = node["children"]
        if not kids:
            lines.append(f"{ind}{'/'.join(segments)}{node['note'] or ''}")
            return
        if len(kids) == 1:
            only = next(iter(kids))
            emit(kids[only], ind, segments + [only])
            return
        lines.append(f"{ind}{'/'.join(segments)} ({len(kids)}):")
        for name in sorted(kids):
            emit(kids[name], ind + "  ", [name])

    node, base = root, []
    if len(root["children"]) == 1 and "~" in root["children"]:
        home = root["children"]["~"]
        if home["children"]:
            node, base = home, ["~"]
    for name in sorted(node["children"]):
        emit(node["children"][name], indent, base + [name])
    return lines


def _render_sections(sections, plan, *, count_color=green, item_color=dim, tree=False):
    by_title = {}
    for section in sections:
        if section.items:
            by_title.setdefault(section.title, []).append(section)
    lines = []
    for title, groups in by_title.items():
        count = sum(len(section.items) for section in groups)
        lines.append(f"{bold(title)} {count_color(f'({count})')}:")
        for section in groups:
            if section.group is not None:
                lines.append(f"  {yellow(section.group)} {dim(f'({len(section.items)})')}:")
            indent = "    " if section.group is not None else "  "
            items = [_shorten_text(item, plan) for item in section.items]
            if tree and _treeable(items):
                lines.extend(item_color(line) for line in _tree_lines(items, indent))
            else:
                lines.extend(indent + item_color(item) for item in items)
        lines.append("")
    return lines


def _action_note(action):
    return _ACTION_NOTES.get(action, f" [{action}]")


def _adopts(op):
    """True when a link already matches but its ownership is not yet recorded."""
    return _get(op, "action") in {"keep", "unchanged"} and not _get(op, "owned", True)


def describe_sync_plan(plan, *, footer=(), full=False) -> str:
    """Render what a sync would change, or every destination when ``full``.

    The default view counts unchanged links and exclusions instead of listing
    them, and shows layer overrides only for destinations that change. Conflicts
    and warnings are always listed.
    """
    imported = [str(layer) for layer in _get(plan, "layers", ()) if layer != _get(plan, "target")]
    lines = [f"{bold('Imported layers:')} {cyan(' '.join(imported) or 'none')}", ""]
    inventory = defaultdict(lambda: defaultdict(list))
    conflicts, stale, excluded = [], [], {}
    changed, unchanged = set(), 0
    for op in sorted(_get(plan, "operations", ()), key=lambda op: str(_get(op, "destination"))):
        destination = Path(_get(op, "destination"))
        source, action = _get(op, "desired_source"), _get(op, "action")
        path = _display_path(destination, plan)
        if _excluded(op, plan):
            protection = _get(op, "protection") or "exclusion"
            excluded[path] = f" (protected: {protection})"
            if _get(op, "conflict"):
                conflicts.append(
                    f"{path}: {_get(op, 'conflict')} (protected: {protection}; left untouched)"
                )
            continue
        if not full and action in {"keep", "unchanged"} and not _adopts(op):
            unchanged += 1
            continue
        changed.add(destination)
        if action == "remove":
            stale.append(path)
        if source is not None and action != "remove":
            title, group = _category(op, plan)
            if title == "NixOS configuration":
                root = _system_root(plan, destination)
                relative = destination.relative_to(root)
                path = (
                    str(Path(*relative.parts[1:])) if relative.parts[0] == group else str(relative)
                )
            elif title == "Claude Code personal wiring":
                path += f" -> {_display_path(source, plan)}"
            note = _ADOPT_NOTE if not full and _adopts(op) else _action_note(action)
            inventory[title][group].append(path + note)
        if _get(op, "conflict"):
            reason = str(_get(op, "conflict"))
            protection = _get(op, "protection")
            if protection and protection not in reason:
                reason += f"; protected: {protection}"
            disposition = (
                "back up and replace"
                if action == "backup"
                else "skipped; left untouched"
                if action == "skip"
                else f"{action} without backup"
            )
            conflicts.append(f"{_display_path(destination, plan)}: {reason} ({disposition})")
    sections = []
    for title in (
        "NixOS configuration",
        "Dotfiles",
        "Agent skills (personal)",
        "Claude Code personal wiring",
        "Claude Code skills (work)",
        "Claude Code plugins",
    ):
        for group in sorted(
            inventory[title], key=lambda group: (not group.startswith("common-"), group)
        ):
            sections.append(Section(title, tuple(inventory[title][group]), group))
    lines.extend(_render_sections(sections, plan, tree=True))
    if full:
        exclusions = tuple(path + reason for path, reason in sorted(excluded.items()))
        lines.extend(
            _render_sections(
                [Section("Exclusions", exclusions)], plan, count_color=yellow, tree=True
            )
        )
    lines.extend(
        _render_sections(
            [
                Section("Stale symlinks to remove", tuple(stale)),
                Section("Conflicts", tuple(conflicts)),
            ],
            plan,
            count_color=red,
            tree=True,
        )
    )
    overrides = tuple(
        f"{_display_path(destination, plan)}: "
        f"{_source_layer(old, plan)} -> {_source_layer(new, plan)}"
        for destination, old, new in _get(plan, "overrides", ())
        if full or Path(destination) in changed
    )
    lines.extend(
        _render_sections(
            [
                Section("Layer overrides", overrides),
                Section("Warnings", tuple(_get(plan, "warnings", ()))),
            ],
            plan,
            count_color=yellow,
            tree=True,
        )
    )
    if not full:
        if not changed:
            lines.append("No link changes.")
        hidden = [
            f"{count} {name}"
            for count, name in ((unchanged, "unchanged"), (len(excluded), "excluded"))
            if count
        ]
        if hidden:
            lines.append(dim(f"Not shown: {', '.join(hidden)} (use --full to list)."))
    lines.extend(_shorten_text(line, plan) for line in footer)
    return "\n".join(lines).rstrip()


def ask_confirmation(message=CONFIRM_PROMPT, *, input_fn=None) -> bool:
    """Read one key on a TTY, or one line from an injected/non-TTY reader."""
    if input_fn is not None or not sys.stdin.isatty():
        return (input_fn or input)(message).strip().lower() in {"y", "yes"}
    print(message, end="", flush=True)
    fd = sys.stdin.fileno()
    previous = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        response = sys.stdin.read(1)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, previous)
    print()
    return response.lower() == "y"


def render_sync_result(plan, result) -> str:
    """Summarize mutation results without repeating the desired inventory.

    Explicit result counters take precedence. For ownership-only results, count
    retained desired links and check whether stale destinations remain. Adapters
    can supply counters for generated files or more precise operation outcomes.
    """
    plan = _get(result, "plan", plan)
    counts = dict.fromkeys(("created", "updated", "unchanged", "removed", "skipped"), 0)
    ownership = _get(result, "ownership")
    for op in _get(plan, "operations", ()):
        action = _get(op, "action")
        bucket = {
            "create": "created",
            "replace": "updated",
            "update": "updated",
            "backup": "updated",
            "keep": "unchanged",
            "unchanged": "unchanged",
            "remove": "removed",
        }.get(action, "skipped")
        source, destination = _get(op, "desired_source"), _get(op, "destination")
        if _excluded(op, plan):
            bucket = "skipped"
        elif action == "remove" and ownership is not None and os.path.lexists(destination):
            bucket = "skipped"
        elif source is not None and ownership is not None and bucket != "skipped":
            recorded = ownership.get(str(destination), ownership.get(destination))
            if recorded is None or str(recorded) != str(source):
                bucket = "skipped"
        counts[bucket] += 1
    for name in counts:
        value = _get(result, name)
        if value is not None:
            counts[name] = value if isinstance(value, int) else len(value)
    backups = tuple(_get(result, "backups", ()))
    errors = tuple(_get(result, "errors", ()))
    warnings = tuple(_get(result, "warnings", ()))
    conflicts = tuple(_get(result, "conflicts", ()))
    if conflicts and _get(result, "skipped") is None:
        counts["skipped"] = max(counts["skipped"], len(conflicts))
    lines = [
        bold("Sync result:")
        + " "
        + ", ".join(f"{count} {name}" for name, count in counts.items())
        + f", {len(backups)} backups.",
        "",
    ]
    lines.extend(_render_sections([Section("Backups", tuple(map(str, backups)))], plan, tree=True))
    lines.extend(_render_sections([Section("Warnings", warnings)], plan, count_color=yellow))
    lines.extend(
        _render_sections(
            [Section("Preserved conflicts", tuple(map(str, conflicts)))],
            plan,
            count_color=yellow,
            tree=True,
        )
    )
    lines.extend(_render_sections([Section("Errors", errors)], plan, count_color=red))
    generation = _get(result, "generation")
    if generation is not None:
        lines.append(f"Generation: {_shorten_text(generation, plan)}")
    if _get(result, "complete") is False:
        lines.append("Sync is partial; resolve the reported conflicts before retrying.")
    return "\n".join(lines).rstrip()


def _freeze(value):
    if is_dataclass(value) and not isinstance(value, type):
        return tuple((field.name, _freeze(getattr(value, field.name))) for field in fields(value))
    if isinstance(value, Mapping):
        return tuple(sorted(((str(key), _freeze(item)) for key, item in value.items())))
    if isinstance(value, (tuple, list)):
        return tuple(map(_freeze, value))
    if isinstance(value, (set, frozenset)):
        return tuple(sorted(map(_freeze, value), key=repr))
    if hasattr(value, "__dict__"):
        return _freeze(vars(value))
    return value


def run_sync(
    *,
    planner,
    applier,
    dry_run=False,
    confirm=None,
    input_fn=None,
    output=print,
    describe=None,
    lock=None,
    signature=None,
    cancelled_status=1,
) -> int:
    """Plan, display once, obtain consent, recheck under a lock, then apply.

    A plan that reports itself ``settled`` succeeds without consent or applying.
    ``confirm`` receives exactly the description sent to ``output``. ``lock``
    may be a context manager or a no-argument context-manager factory. A custom
    ``signature(plan)`` can include additional caller-managed filesystem state;
    otherwise all stored plan fields are compared, including operation identity.
    """
    try:
        plan = planner()
        description = (describe or describe_sync_plan)(plan)
        expected = _freeze((signature or _freeze)(plan)) if not dry_run else None
    except (OSError, ValueError, RuntimeError) as exc:
        output(f"Error: {exc}")
        return 1
    output(description)
    if dry_run:
        output("Dry-run: no changes made.")
        return 0
    if _get(plan, "settled", False):
        output("Already in sync; nothing to do.")
        return 0
    accepted = confirm(description) if confirm is not None else ask_confirmation(input_fn=input_fn)
    if not accepted:
        output("Operation cancelled.")
        return cancelled_status
    try:
        context = (
            lock if hasattr(lock, "__enter__") else lock() if lock is not None else nullcontext()
        )
        with context:
            current = planner()
            if _freeze((signature or _freeze)(current)) != expected:
                output("Sync plan changed after confirmation; review a fresh dry-run.")
                return 1
            result = applier(current)
        output(render_sync_result(current, result))
        return 1 if _get(result, "errors") or _get(result, "complete") is False else 0
    except (OSError, ValueError, RuntimeError) as exc:
        output(f"Error: {exc}")
        return 1
