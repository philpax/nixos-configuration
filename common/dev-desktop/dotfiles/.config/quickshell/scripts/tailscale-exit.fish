#!/usr/bin/env fish

# Waybar module for Tailscale exit node status
# Displays whether exit node is active and toggles on click

# Source just the exit-node variable, not all of config.fish.
source ~/.config/fish/conf.d/tailscale-exit-node.fish 2>/dev/null

function get_status
    set -l status_json (tailscale status --json 2>/dev/null)

    if test $status -ne 0
        echo '{"text": "ts err", "tooltip": "Tailscale not running", "class": "error"}'
        return
    end

    set -l exit_node_active (echo $status_json | jq -r '.ExitNodeStatus.Online // false')

    if test "$exit_node_active" = "true"
        echo '{"text": "ts exit", "tooltip": "Exit node: '$TAILSCALE_EXIT_NODE'", "class": "on"}'
    else
        echo '{"text": "ts", "tooltip": "Exit node: off", "class": "off"}'
    end
end

function toggle
    set -l status_json (tailscale status --json 2>/dev/null)
    set -l exit_node_active (echo $status_json | jq -r '.ExitNodeStatus.Online // false')

    if test "$exit_node_active" = "true"
        pkexec tailscale set --exit-node=
    else
        pkexec tailscale set --exit-node="$TAILSCALE_EXIT_NODE"
    end
end

switch "$argv[1]"
    case toggle
        toggle
    case '*'
        get_status
end
