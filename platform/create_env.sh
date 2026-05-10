#!/usr/bin/env bash
# ============================================================
# platform/create_env.sh
# Spin up a new isolated sandbox environment.
#
# Usage:
#   ./create_env.sh <name> [ttl_seconds]
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_DIR="$ROOT_DIR/envs"
NGINX_CONF_DIR="$ROOT_DIR/nginx/conf.d"

ENV_NAME="${1:-}"
TTL="${2:-1800}"

if [[ -z "$ENV_NAME" ]]; then
    echo "❌  Usage: $0 <name> [ttl_seconds]"
    exit 1
fi

if ! [[ "$TTL" =~ ^[0-9]+$ ]]; then
    echo "❌  TTL must be a positive integer (seconds). Got: $TTL"
    exit 1
fi

if [[ -f /proc/sys/kernel/random/uuid ]]; then
    UUID_RAW=$(cat /proc/sys/kernel/random/uuid | tr -d '-')
else
    UUID_RAW=$(od -x /dev/urandom | head -1 | awk '{print $2$3$4$5}')
fi
ENV_ID="env-${UUID_RAW:0:8}"

LOG_DIR="$ROOT_DIR/logs/$ENV_ID"
STATE_FILE="$ENV_DIR/$ENV_ID.json"
NGINX_CONF="$NGINX_CONF_DIR/$ENV_ID.conf"
CONTAINER_NAME="sandbox-$ENV_ID-app"
NETWORK_NAME="sandbox-$ENV_ID"

mkdir -p "$ENV_DIR" "$LOG_DIR" "$NGINX_CONF_DIR" "$ROOT_DIR/logs/archived"

echo ""
echo "🚀  Creating environment..."
echo "    Name : $ENV_NAME"
echo "    ID   : $ENV_ID"
echo "    TTL  : ${TTL}s"
echo ""

echo "  [1/6] Creating Docker network: $NETWORK_NAME"
docker network create "$NETWORK_NAME" > /dev/null

echo "  [2/6] Starting app container: $CONTAINER_NAME"
docker run -d \
    --name "$CONTAINER_NAME" \
    --network sandbox-global \
    --label "sandbox.env=$ENV_ID" \
    --label "sandbox.name=$ENV_NAME" \
    -e "SANDBOX_ENV_ID=$ENV_ID" \
    -e "SANDBOX_ENV_NAME=$ENV_NAME" \
    sandbox-demo-app > /dev/null

docker network connect "$NETWORK_NAME" "$CONTAINER_NAME" > /dev/null
sleep 1
# After the docker network connect line in create_env.sh, add this:
sleep 2
docker network connect sandbox-global "$CONTAINER_NAME" 2>/dev/null || true
# Write nginx config — location block only (no server{} wrapper).
# It gets included INSIDE the main server block in nginx.conf.
# Escaping: $ENV_ID and $CONTAINER_NAME are Bash variables (no backslash).
# $host, $remote_addr, $1 are Nginx variables (need backslash so Bash ignores them).
# 3. Write Nginx location config using container IP (bypasses Docker DNS issues)
echo "  [3/6] Registering Nginx route: /$ENV_ID/"

# Get container's IP on sandbox-global network
CONTAINER_IP=$(docker inspect "$CONTAINER_NAME" | \
    python3 -c "import json,sys; \
    d=json.load(sys.stdin); \
    print(d[0]['NetworkSettings']['Networks']['sandbox-global']['IPAddress'])")

if [[ -z "$CONTAINER_IP" ]]; then
    echo "ERROR: Could not get container IP on sandbox-global"
    exit 1
fi

echo "  [3/6] Container IP: $CONTAINER_IP"

NGINX_TMP="${NGINX_CONF}.tmp"
{
    echo "# Auto-generated for environment: $ENV_ID"
    echo "location /$ENV_ID/ {"
    echo "    rewrite ^/$ENV_ID/(.*)$ /\$1 break;"
    echo "    proxy_pass http://$CONTAINER_IP:8080;"
    echo "    proxy_http_version 1.1;"
    echo "    proxy_set_header Host \$host;"
    echo "    proxy_set_header X-Real-IP \$remote_addr;"
    echo "    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;"
    echo "}"
} > "$NGINX_TMP"
mv "$NGINX_TMP" "$NGINX_CONF"
docker exec sandbox-nginx nginx -s reload 2>/dev/null || \
    echo "  ⚠️  Could not reload Nginx"

echo "  [4/6] Starting log shipping → logs/$ENV_ID/app.log"
docker logs -f "$CONTAINER_NAME" >> "$LOG_DIR/app.log" 2>&1 &
LOG_PID=$!

if ! kill -0 "$LOG_PID" 2>/dev/null; then
    echo "  ⚠️  Log-shipping process failed to start"
    LOG_PID=0
fi

echo "  [5/6] Writing state file → envs/$ENV_ID.json"
CREATED_AT=$(date +%s)
cat > "${STATE_FILE}.tmp" << STATE
{
  "id":           "$ENV_ID",
  "name":         "$ENV_NAME",
  "created_at":   $CREATED_AT,
  "ttl":          $TTL,
  "expires_at":   $((CREATED_AT + TTL)),
  "status":       "running",
  "container":    "$CONTAINER_NAME",
  "network":      "$NETWORK_NAME",
  "log_pid":      $LOG_PID,
  "url":          "http://localhost/$ENV_ID/"
}
STATE
mv "${STATE_FILE}.tmp" "$STATE_FILE"

EXPIRES_AT=$((CREATED_AT + TTL))
echo "  [6/6] Done ✅"
echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║  Environment ready                           ║"
printf "║  ID  : %-37s║\n" "$ENV_ID"
printf "║  URL : %-37s║\n" "http://localhost/$ENV_ID/"
printf "║  TTL : %-37s║\n" "${TTL}s"
 echo "╚══════════════════════════════════════════════╝"
echo ""
echo done
