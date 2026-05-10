#!/usr/bin/env bash
# simulate_outage.sh — Trigger different types of failures.
# Usage: ./simulate_outage.sh --env <env_id> --mode <mode>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_DIR="$ROOT_DIR/envs"

ENV_ID=""
MODE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --env)   ENV_ID="$2"; shift 2 ;;
        --mode)  MODE="$2";   shift 2 ;;
        *)
            echo "❌  Unknown flag: $1"
            exit 1
            ;;
    esac
done

if [[ -z "$ENV_ID" || -z "$MODE" ]]; then
    echo "❌  Both --env and --mode are required."
    exit 1
fi

STATE_FILE="$ENV_DIR/$ENV_ID.json"
if [[ ! -f "$STATE_FILE" ]]; then
    echo "❌  Environment '$ENV_ID' not found."
    exit 1
fi

# ── SAFETY GUARD ───────────────────────────────────────────────
# This guard MUST be here. Without it, a typo could kill Nginx itself.
CONTAINER="sandbox-$ENV_ID-app"
PROTECTED=("sandbox-nginx" "sandbox-api" "sandbox-daemon")

for protected in "${PROTECTED[@]}"; do
    if [[ "$CONTAINER" == "$protected" ]]; then
        echo "🛑  BLOCKED: Cannot simulate against protected container '$CONTAINER'."
        exit 1
    fi
done

# Also validate the container name looks like a real sandbox env
if [[ ! "$CONTAINER" =~ ^sandbox-env-[a-f0-9]+-app$ ]]; then
    echo "🛑  BLOCKED: '$CONTAINER' doesn't look like a sandbox container."
    exit 1
fi

_update_status() {
    local new_status="$1"
    local tmp="${STATE_FILE}.tmp"
    sed "s/\"status\":[[:space:]]*\"[^\"]*\"/\"status\": \"$new_status\"/" "$STATE_FILE" > "$tmp"
    mv "$tmp" "$STATE_FILE"
}

echo ""
echo "⚡  Simulating: mode=$MODE on $ENV_ID"
echo ""

case "$MODE" in
    crash)
        docker kill "$CONTAINER"
        _update_status "crashed"
        echo "  💥  Container killed. Health monitor will catch this within 30s."
        ;;
    pause)
        docker pause "$CONTAINER"
        _update_status "paused"
        echo "  ⏸️   Container paused (frozen). Use recover to unpause."
        ;;
    network)
        docker network disconnect sandbox-global "$CONTAINER"
        _update_status "network-isolated"
        echo "  🔌  Network disconnected. Nginx will return 502."
        ;;
    recover)
        CONTAINER_STATUS=$(docker inspect --format='{{.State.Status}}' "$CONTAINER" 2>/dev/null || echo "missing")
        if [[ "$CONTAINER_STATUS" == "exited" || "$CONTAINER_STATUS" == "missing" ]]; then
            docker start "$CONTAINER"
        elif [[ "$CONTAINER_STATUS" == "paused" ]]; then
            docker unpause "$CONTAINER"
        else
            NETWORKS=$(docker inspect --format='{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$CONTAINER")
            if [[ "$NETWORKS" != *"sandbox-global"* ]]; then
                docker network connect sandbox-global "$CONTAINER"
            fi
        fi
        _update_status "running"
        echo "  ✅  Recovery complete."
        ;;
    stress)
        docker exec -d "$CONTAINER" sh -c "stress-ng --cpu 2 --timeout 30s" 2>/dev/null || {
            echo "  ⚠️  stress-ng not found. Add it to demo-app/Dockerfile."
            exit 1
        }
        echo "  🔥  CPU stress running for 30s."
        ;;
    *)
        echo "❌  Unknown mode: $MODE. Use: crash | pause | network | recover | stress"
        exit 1
        ;;
esac
