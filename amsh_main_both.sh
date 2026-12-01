#!/usr/bin/env bash
# amsh.sh — Main entry point for AutomounterShell

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${1:-$SCRIPT_DIR/amsh.fstab}"
AMSH_STATE_DIR="/tmp/amsh_state_$$"
WATCHDOG_PID=""

source "$SCRIPT_DIR/amsh_core.sh"
source "$SCRIPT_DIR/amsh_exec.sh"

amsh_cleanup() {
    if [[ -n "$WATCHDOG_PID" ]] && kill -0 "$WATCHDOG_PID" 2>/dev/null; then
        kill "$WATCHDOG_PID" 2>/dev/null
        wait "$WATCHDOG_PID" 2>/dev/null
    fi
    rm -rf "$AMSH_STATE_DIR"
}

if [[ "$EUID" -ne 0 ]]; then
    echo "Warning: amsh is not running as root; mount/umount may fail without sudo." >&2
fi

mkdir -p "$AMSH_STATE_DIR"
trap amsh_cleanup EXIT INT TERM

amsh_load_config "$CONFIG_FILE" || exit 1

# Start background timer daemon
amsh_watchdog &
WATCHDOG_PID=$!

# Main interactive shell loop
while true; do
    if ! IFS= read -r -e -p "amsh> " line; then
        echo ""
        break
    fi

    # Trim leading whitespace
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" ]] && continue

    # Extract first word (command name) and remaining arguments
    cmd="${line%%[[:space:]]*}"
    if [[ "$line" == *[[:space:]]* ]]; then
        args="${line#*[[:space:]]}"
        args="${args#"${args%%[![:space:]]*}"}"
    else
        args=""
    fi

    case "$cmd" in
        exit|quit)
            break
            ;;
        cd)
            amsh_cd "$args"
            ;;
        *)
            amsh_run_external "$line"
            ;;
    esac
done