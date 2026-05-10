#!/usr/bin/env bash
# destroy_env.sh — Cleanly tear down a sandbox environment.
# Usage: ./destroy_env.sh <env_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_DIR="$ROOT_DIR/envs"

ENV_ID="${1:-}"

if [[ -z "$ENV_ID" ]]; then
    echo "❌  Usage: $0 <env_id>"
    exit 1
fi

STATE_FILE="$ENV_DIR/$ENV_ID.json"

if [[ ! -f "$STATE_FILE" ]]; then
    echo "❌  No state file found for $ENV_ID (already destroyed?)"
    exit 1
fi

# Parse JSON without jq (grep + sed)
_json_get() { grep -o "\"$1\":[[:space:]]*[^,}]*" "$STATE_FILE" | sed 's/.*:[[:space:]]*//' | tr -d '"'; }

CONTAINER=$(_json_get container)
NETWORK=$(_json_get network)
LOG_PID=$(_json_get log_pid)
ENV_NAME=$(_json_get name)

LOG_DIR="$ROOT_DIR/logs/$ENV_ID"
ARCHIVE_DIR="$ROOT_DIR/logs/archived/$ENV_ID"
NGINX_CONF="$ROOT_DIR/nginx/conf.d/$ENV_ID.conf"

echo ""
echo "🗑️   Destroying environment: $ENV_ID ($ENV_NAME)"

# ── STEP 1: Kill log-shipping process ──────────────────────────
# MUST happen BEFORE removing the container.
# If the container is gone and 'docker logs -f' is still running,
# it becomes a zombie process eating resources.
echo "  [1/5] Stopping log shipping (PID: $LOG_PID)"
if [[ -n "$LOG_PID" ]] && [[ "$LOG_PID" != "0" ]] && kill -0 "$LOG_PID" 2>/dev/null; then
    kill "$LOG_PID" 2>/dev/null || true
    for _ in {1..3}; do
        kill -0 "$LOG_PID" 2>/dev/null || break
        sleep 1
    done
    kill -9 "$LOG_PID" 2>/dev/null || true  # force-kill if still alive
fi

# ── STEP 2: Remove all labeled containers ──────────────────────
echo "  [2/5] Removing containers (label: sandbox.env=$ENV_ID)"
CONTAINER_IDS=$(docker ps -aq --filter "label=sandbox.env=$ENV_ID" 2>/dev/null || true)
if [[ -n "$CONTAINER_IDS" ]]; then
    echo "$CONTAINER_IDS" | xargs docker rm -f 2>/dev/null || true
fi
docker rm -f "$CONTAINER" 2>/dev/null || true  # fallback by name

# ── STEP 3: Remove Docker network ──────────────────────────────
echo "  [3/5] Removing Docker network: $NETWORK"
docker network rm "$NETWORK" 2>/dev/null || true

# ── STEP 4: Remove Nginx config and reload ─────────────────────
echo "  [4/5] Deregistering Nginx route"
if [[ -f "$NGINX_CONF" ]]; then
    rm -f "$NGINX_CONF"
    docker exec sandbox-nginx nginx -s reload 2>/dev/null || true
fi

# ── STEP 5: Archive logs, delete state file ────────────────────
echo "  [5/5] Archiving logs → logs/archived/$ENV_ID/"
mkdir -p "$ARCHIVE_DIR"
if [[ -d "$LOG_DIR" ]]; then
    cp -r "$LOG_DIR/." "$ARCHIVE_DIR/" 2>/dev/null || true
    rm -rf "$LOG_DIR"
fi
cp "$STATE_FILE" "$ARCHIVE_DIR/state.json" 2>/dev/null || true
rm -f "$STATE_FILE"

echo ""
echo "✅  Environment $ENV_ID destroyed. Logs archived."
echo ""
