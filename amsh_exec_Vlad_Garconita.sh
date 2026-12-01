#!/usr/bin/env bash
# amsh_exec.sh — External command scanner, sh -c dispatcher, and auto-unmount watchdog
# Author: Vlad

# Scan all tokens in an external command line and mount any traversed mountpoints
amsh_scan_command_paths() {
    local cmd_line="$1"
    local -a tokens=()

    # Read whitespace-separated tokens safely without pathname glob expansion
    set -f
    read -ra tokens <<< "$cmd_line"
    set +f

    local token candidate
    for token in "${tokens[@]}"; do
        # Skip shell operators
        case "$token" in
            "|"|"||"|"&&"|";"|"<"|">"|">>") continue ;;
        esac

        # Handle flags with attached paths like --output=/mnt/amsh_disk1/out.txt
        if [[ "$token" == -*=* ]]; then
            candidate="${token#*=}"
        else
            candidate="$token"
        fi

        # Strip simple surrounding quotes if entered by the user
        candidate="${candidate%\"}"
        candidate="${candidate#\"}"
        candidate="${candidate%\'}"
        candidate="${candidate#\'}"

        amsh_prepare_path "$candidate"
    done
}

# Execute external commands via sh -c after mounting any required paths
amsh_run_external() {
    local cmd_line="$1"
    amsh_scan_command_paths "$cmd_line"
    sh -c "$cmd_line"
}

# Background watchdog: checks process usage and unmounts expired mountpoints
amsh_watchdog() {
    local poll_interval=5

    while true; do
        sleep "$poll_interval"
        [[ ! -d "$AMSH_STATE_DIR" ]] && exit 0

        local now i mp timeout ts_file last_used elapsed
        now="$(date +%s)"

        for i in "${!AMSH_MOUNTS[@]}"; do
            mp="${AMSH_MOUNTS[$i]}"
            timeout="${AMSH_TIMEOUTS[$i]}"

            # Only check entries currently mounted in the OS
            if ! mountpoint -q "$mp"; then
                continue
            fi

            ts_file="$(amsh_state_file "$mp")"

            # Check if any process has an open file or working directory inside $mp
            if fuser -m "$mp" >/dev/null 2>&1; then
                amsh_touch_timestamp "$mp"
                continue
            fi

            # Initialize timestamp if mount existed before amsh started
            if [[ ! -f "$ts_file" ]]; then
                amsh_touch_timestamp "$mp"
                continue
            fi

            last_used="$(cat "$ts_file" 2>/dev/null || echo "$now")"
            elapsed=$(( now - last_used ))

            if (( elapsed >= timeout )); then
                echo ""
                echo "[amsh-watchdog] Idle timeout (${timeout}s) reached for $mp; unmounting..."
                if umount "$mp" 2>/dev/null; then
                    rm -f "$ts_file"
                    echo "[amsh-watchdog] Unmounted $mp."
                else
                    echo "[amsh-watchdog] $mp busy; keeping mounted."
                fi
            fi
        done
    done
}