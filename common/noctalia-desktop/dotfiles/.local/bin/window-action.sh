#!/usr/bin/env bash
# Window actions via umbriel IPC (niri parity: resize presets + center).
# Umbriel has no pixel sizing; the presets convert to extents relative to the
# focused output's usable area.
actions=(
    "resize 1280x720"
    "resize 1600x900"
    "resize 1920x1080"
    "center"
)
res=$(printf '%s\n' "${actions[@]}" | fuzzel --dmenu --prompt "Window action:")
[ -z "$res" ] && exit 0
if [ "$res" = "center" ]; then
    umbriel msg column-center
    exit 0
fi
res=${res#resize }
if [[ ! "$res" =~ ^([0-9]+)x([0-9]+)$ ]]; then
    notify-send "window-action" "Invalid resolution: $res (expected WxH, e.g. 1280x960)"
    exit 1
fi
w=${BASH_REMATCH[1]}
h=${BASH_REMATCH[2]}
# TODO(trial): confirm the usable_area/logical_size key names against
# `umbriel outputs --json`; the fallback is the paprika panel.
dims=$(umbriel outputs --json | jq -r '.[] | select(.focused) | (.usable_area // .logical_size) | "\(.width) \(.height)"' 2>/dev/null)
[ -n "$dims" ] || dims="1920 1080"
read -r uw uh <<< "$dims"
frac() { jq -nr --argjson a "$1" --argjson b "$2" '$a/$b | .*1000 | round / 1000'; }
umbriel msg window-set-primary-extent "$(frac "$w" "$uw")"
umbriel msg window-set-secondary-extent "$(frac "$h" "$uh")"
