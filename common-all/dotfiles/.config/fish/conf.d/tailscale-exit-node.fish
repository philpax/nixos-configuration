# The Tailscale exit node this user routes through. Sourced by config.fish
# (the ts-exit aliases) and by quickshell's tailscale-exit.fish, which must
# not re-run all of config.fish just to read one variable.
set -gx TAILSCALE_EXIT_NODE 'redline.tail2ec174.ts.net.'
