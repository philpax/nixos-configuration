#!/usr/bin/env bash
# Resize the focused window to a size in pixels, or center its column.
# Usage: window-action.sh ["resize WxH" | center]; prompts without an argument.
actions=(
    "resize 1280x720"
    "resize 1600x900"
    "resize 1920x1080"
    center
)
res=${1-$(printf '%s\n' "${actions[@]}" | fuzzel --dmenu --prompt "Window action:")}
[ -z "$res" ] && exit 0

win=$(umbriel focused-window --json)
floating=$(jq -r '.floating' <<<"$win")
if [ "$res" = "center" ]; then
    if [ "$floating" = true ]; then
        umbriel msg window-center
    else
        umbriel msg column-center
    fi
    exit
fi
res=${res#resize }
if [[ ! "$res" =~ ^([0-9]+)x([0-9]+)$ ]]; then
    notify-send "window-action" "Invalid resolution: $res (expected WxH, e.g. 1280x960)"
    exit 1
fi

# Umbriel sizes windows as fractions of the usable area. A tiled window's share also covers its
# borders and one gap, out of an area less the struts and one gap.
gap=0 border=0 struts_x=0 struts_y=0
if [ "$floating" != true ]; then
    gap=$(umbriel config get layout.gap)
    border=$(umbriel config get appearance.border_width)
    struts_x=$(($(umbriel config get layout.struts.left) + $(umbriel config get layout.struts.right)))
    struts_y=$(($(umbriel config get layout.struts.top) + $(umbriel config get layout.struts.bottom)))
fi
output=$(jq -r '.output' <<<"$win")
read -r width height < <(umbriel outputs --json | jq -r --arg output "$output" \
    --argjson w "${BASH_REMATCH[1]}" --argjson h "${BASH_REMATCH[2]}" \
    --argjson gap "$gap" --argjson border "$border" \
    --argjson x "$struts_x" --argjson y "$struts_y" '
    def share($size; $area): ($size + $gap + 2 * $border) / ($area - $gap);
    .[] | select(.name == $output) | .usable_area
    | "\(share($w; .width - $x)) \([share($h; .height - $y), 1] | min)"')
umbriel msg window-set-primary-extent "$width"
umbriel msg window-set-secondary-extent "$height"
