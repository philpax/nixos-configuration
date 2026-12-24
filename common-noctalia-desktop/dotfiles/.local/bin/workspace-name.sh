#!/usr/bin/env bash
# Name, rename, or clear the focused workspace (niri parity: Mod+N). Umbriel
# has no runtime rename action, so the script edits the checked-in per-machine
# file ~/.config/umbriel/workspaces.toml and reloads the config. Renames are
# uncommitted changes in the repo tree: commit them to keep them, or git
# checkout the file to restore the checked-in names. Names are single words
# (the file format is line-oriented).
set -eu
# Umbriel reads config from HOME-based paths, so edit the same file the
# config include names (not an XDG override).
dir="$HOME/.config/umbriel"
file="$dir/workspaces.toml"

# A machine without the file starts from an empty one; sync normally provides it.
[ -f "$file" ] || : > "$file"

name=$(fuzzel --dmenu --prompt "Workspace name (-=clear current): ")
[ -n "$name" ] || exit 0
case "$name" in
    *[[:space:]]*)
        notify-send "workspace-name" "Workspace names must be a single word."
        exit 1
        ;;
esac

cur=$(umbriel workspaces --json | jq -r '.[] | select(.focused) | .name // empty')
names=$(awk '/^name = /{gsub(/"/, "", $3); print $3}' "$file")

if [ "$name" = "-" ]; then
    [ -n "$cur" ] || { notify-send "workspace-name" "The focused workspace has no name to clear."; exit 1; }
    new=$(printf '%s\n' "$names" | awk -v c="$cur" '$0 != c')
    note="cleared '$cur'"
else
    if [ -n "$names" ] && printf '%s\n' "$names" | grep -qxF "$name"; then
        notify-send "workspace-name" "A workspace named '$name' already exists."
        exit 1
    fi
    if [ -n "$cur" ] && printf '%s\n' "$names" | grep -qxF "$cur"; then
        # Rename in place: the workspace keeps its position in the list.
        new=$(printf '%s\n' "$names" | awk -v c="$cur" -v n="$name" '$0 == c { print n; next } { print }')
        note="renamed '${cur:-?}' -> '$name'"
    else
        # The focused workspace is numbered or unnamed: declare the name.
        new=$(printf '%s\n' "$names" "$name" | awk 'NF')
        note="named '${cur:-?}' -> '$name'"
    fi
fi

{
    printf '# Workspace names, edited by workspace-name.sh (Mod+N).\n'
    printf '# Commit changes to keep them; git checkout restores the baseline.\n'
    for n in $new; do
        printf '[[workspace]]\nname = %s\n\n' "$(jq -Rc . <<<"$n")"
    done
} > "$file"

umbriel msg config-reload >/dev/null
notify-send "workspace-name" "$note"
