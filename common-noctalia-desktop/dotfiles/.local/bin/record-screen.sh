#!/usr/bin/env bash
set -eu

PID_FILE="/tmp/screen-recorder.pid"
PATH_FILE="/tmp/screen-recorder.path"
RECORDING_DIR="$HOME/Videos/Recordings"

# If already recording, stop it
if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    kill -INT "$(cat "$PID_FILE")"
    wait "$(cat "$PID_FILE")" 2>/dev/null || true
    SAVED_PATH="$(cat "$PATH_FILE" 2>/dev/null || echo "")"
    rm -f "$PID_FILE" "$PATH_FILE"
    if [ -n "$SAVED_PATH" ]; then
        printf '%s' "$SAVED_PATH" | wl-copy
        notify-send "Recording saved" "$(basename "$SAVED_PATH")"
    else
        notify-send "Recording stopped"
    fi
    exit 0
fi

MODE="${1:-area}"
mkdir -p "$RECORDING_DIR"
FILENAME="$RECORDING_DIR/recording-$(date +%Y%m%d-%H%M%S).mp4"

echo "$FILENAME" > "$PATH_FILE"

case "$MODE" in
    area)
        GEOMETRY="$(slurp)" || exit 1
        wf-recorder -g "$GEOMETRY" --audio=@DEFAULT_MONITOR@ -f "$FILENAME" &
        ;;
    window)
        WIN="$(umbriel focused-window --json)"
        IS_FLOATING="$(printf '%s' "$WIN" | jq -r '.floating')"
        if [ "$IS_FLOATING" != "true" ]; then
            notify-send "Recording" "Focused window is not floating; window-record only supports floating windows."
            rm -f "$PATH_FILE"
            exit 1
        fi
        REGION="$(printf '%s' "$WIN" | jq -r 'select(has("w") and has("h") and has("x") and has("y")) | "\(.w|floor)x\(.h|floor)+\(.x|floor)+\(.y|floor)"')"
        if [ -z "$REGION" ]; then
            notify-send "Recording" "Could not read window geometry from umbriel; check focused-window keys."
            rm -f "$PATH_FILE"
            exit 1
        fi
        gpu-screen-recorder -w region -region "$REGION" -f 60 -q high -a default_output -o "$FILENAME" &
        ;;
    *)
        echo "Usage: $0 [area|window]" >&2
        rm -f "$PATH_FILE"
        exit 1
        ;;
esac

echo $! > "$PID_FILE"
notify-send "Recording started" "$(basename "$FILENAME")"
