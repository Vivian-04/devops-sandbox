#!/usr/bin/env bash
# cleanup_daemon.sh — Background TTL reaper.
# Checks every 60 seconds. Destroys expired environments.
# Start: nohup ./cleanup_daemon.sh &
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_DIR="$ROOT_DIR/envs"
LOG_FILE="$ROOT_DIR/logs/cleanup.log"
DESTROY_SCRIPT="$SCRIPT_DIR/destroy_env.sh"
PID_FILE="/tmp/sandbox-daemon.pid"

mkdir -p "$ROOT_DIR/logs"
echo $$ > "$PID_FILE"   # save our own PID so 'make down' can kill us

_log() {
    local msg="[$(date '+%Y-%m-%dT%H:%M:%S')] [cleanup-daemon] $*"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE"
}

_log "Daemon started (PID: $$). Checking every 60 seconds."

while true; do
    NOW=$(date +%s)

    for STATE_FILE in "$ENV_DIR"/*.json; do
        [[ -f "$STATE_FILE" ]] || continue    # skip if glob matched nothing

        _json_get() { grep -o "\"$1\":[[:space:]]*[^,}]*" "$STATE_FILE" | sed 's/.*:[[:space:]]*//' | tr -d '"'; }

        ENV_ID=$(_json_get id)
        EXPIRES_AT=$(_json_get expires_at)
        STATUS=$(_json_get status)

        [[ -z "$ENV_ID" ]]     && continue
        [[ -z "$EXPIRES_AT" ]] && continue

        if (( NOW >= EXPIRES_AT )); then
            _log "Environment $ENV_ID has expired. Destroying..."
            bash "$DESTROY_SCRIPT" "$ENV_ID" >> "$LOG_FILE" 2>&1 && \
                _log "Destroyed $ENV_ID." || \
                _log "ERROR: Failed to destroy $ENV_ID."
        else
            _log "Environment $ENV_ID OK — $((EXPIRES_AT - NOW))s remaining."
        fi
    done

    sleep 60
done
