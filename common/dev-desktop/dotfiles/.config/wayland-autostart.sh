#!/bin/sh
# Autostart for the niri session. Each machine chooses its wallpapers and idle behaviour in
# ~/.config/niri/machine.sh, beside the outputs.kdl that names its monitors.

qs &
mako &
sunsetr &

# swaybg matches outputs by connector (DP-1, HDMI-A-2, ...), but the niri config
# keys outputs by description. Resolve descriptions via `niri msg --json outputs`
# so both files can refer to monitors by the same human-readable name.
connector_of() {
    niri msg --json outputs 2>/dev/null | jq -r --arg d "$1" '
        to_entries[]
        | select("\(.value.make) \(.value.model) \(.value.serial)" == $d)
        | .key
    '
}

# set_wallpaper <connector or description> <image>
set_wallpaper() {
    case "$1" in
        eDP-*|DP-*|HDMI-*|DVI-*|LVDS-*|VGA-*) output="$1" ;;
        *) output=$(connector_of "$1") ;;
    esac
    if [ -n "$output" ]; then
        swaybg -o "$output" -i "$2" &
    else
        echo "wayland-autostart: no connector for '$1'; skipping" >&2
    fi
}

# Seconds of idling before suspending; empty never suspends.
suspend_after=1800

if [ -r ~/.config/niri/machine.sh ]; then
    . ~/.config/niri/machine.sh
fi

swayidle -w timeout 900 'swaylock -f' ${suspend_after:+timeout "$suspend_after" 'systemctl suspend'} &
