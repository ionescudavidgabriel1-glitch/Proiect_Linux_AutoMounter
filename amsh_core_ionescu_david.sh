#!/usr/bin/env bash
# amsh_core.sh — Configuration parsing, path resolution, on-demand mount, and internal cd
# Author: David

declare -a AMSH_DEVICES=()
declare -a AMSH_MOUNTS=()
declare -a AMSH_FSTYPES=()
declare -a AMSH_OPTIONS=()
declare -a AMSH_TIMEOUTS=()

# Convert a mountpoint path (e.g. /mnt/amsh_disk1) into a safe state filename
amsh_state_file() {
    local mp="$1"
    local safe_name
    safe_name="$(printf '%s' "$mp" | tr '/' '_')"
    printf '%s/%s.ts' "$AMSH_STATE_DIR" "$safe_name"
}

# Record or refresh the last-used Unix epoch timestamp for a mountpoint
amsh_touch_timestamp() {
    local mp="$1"
    date +%s > "$(amsh_state_file "$mp")"
}

# Parse amsh.fstab and sort entries by mountpoint length (shortest first for nested mounts)
amsh_load_config() {
    local cfg_file="$1"
    if [[ ! -f "$cfg_file" ]]; then
        echo "amsh: configuration file not found: $cfg_file" >&2
        return 1
    fi

    local sorted_lines
    sorted_lines="$(grep -Ev '^\s*(#|$)' "$cfg_file" | awk '{ print length($2), $0 }' | sort -n | cut -d' ' -f2-)"

    local dev mp fstype opts dump pass timeout
    while read -r dev mp fstype opts dump pass timeout; do
        [[ -z "$dev" || -z "$mp" ]] && continue
        mp="$(realpath -m "$mp")"
        AMSH_DEVICES+=("$dev")
        AMSH_MOUNTS+=("$mp")
        AMSH_FSTYPES+=("${fstype:-auto}")
        AMSH_OPTIONS+=("${opts:-defaults}")
        AMSH_TIMEOUTS+=("${timeout:-300}")
    done <<< "$sorted_lines"
}

# Resolve a user-supplied path against $PWD and mount any traversed fstab entries
amsh_prepare_path() {
    local raw_path="$1"
    [[ -z "$raw_path" ]] && return 0

    # Expand leading ~ if present
    if [[ "$raw_path" == "~" ]]; then
        raw_path="$HOME"
    elif [[ "$raw_path" == "~/"* ]]; then
        raw_path="$HOME/${raw_path:2}"
    fi

    # Canonicalize lexically without requiring target subpaths to exist before mounting
    local resolved
    resolved="$(realpath -m -- "$raw_path" 2>/dev/null)" || return 0

    local i mp
    for i in "${!AMSH_MOUNTS[@]}"; do
        mp="${AMSH_MOUNTS[$i]}"
        if [[ "$resolved" == "$mp" || "$resolved" == "$mp/"* ]]; then
            amsh_ensure_mounted "$i"
        fi
    done
}

# Mount index $i if not already mounted, and refresh its idle timer
amsh_ensure_mounted() {
    local idx="$1"
    local dev="${AMSH_DEVICES[$idx]}"
    local mp="${AMSH_MOUNTS[$idx]}"
    local fstype="${AMSH_FSTYPES[$idx]}"
    local opts="${AMSH_OPTIONS[$idx]}"

    if ! mountpoint -q "$mp"; then
        mkdir -p "$mp"
        echo "[amsh] Mounting $dev -> $mp ($fstype, $opts)..."
        if ! mount -t "$fstype" -o "$opts" "$dev" "$mp"; then
            echo "[amsh] Error: failed to mount $mp" >&2
            return 1
        fi
    fi

    amsh_touch_timestamp "$mp"
    return 0
}

# Internal cd command executed inside the parent amsh process
amsh_cd() {
    local target="${1:-$HOME}"

    if [[ "$target" == "-" ]]; then
        if [[ -z "$OLDPWD" ]]; then
            echo "amsh: cd: OLDPWD not set" >&2
            return 1
        fi
        target="$OLDPWD"
        echo "$target"
    fi

    amsh_prepare_path "$target"

    if ! builtin cd -- "$target"; then
        return 1
    fi
}