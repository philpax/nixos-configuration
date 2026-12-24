#!/usr/bin/env bash
# Move the focused column to a workspace picked from a list (niri parity: the
# old Mod+M prompt used `niri msg workspaces` + fuzzel).
set -eu
ws=$(umbriel workspaces --json | jq -r '.[].name' | fuzzel --dmenu --prompt "Move to workspace: ")
[ -n "$ws" ] || exit 0
umbriel msg column-move-to-workspace "$ws"
