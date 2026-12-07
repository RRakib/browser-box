#!/bin/bash
# Checks settings, writes the Caddy config, then starts every process under supervisord.
set -euo pipefail

die() { echo "browser-box: $*" >&2; exit 1; }

: "${MCP_TOKEN:?browser-box: set MCP_TOKEN (the secret part of the connector URL)}"
: "${SCREEN_PASS:?browser-box: set SCREEN_PASS (password for the remote screen)}"
[[ "$MCP_TOKEN" =~ ^[A-Za-z0-9_-]{24,}$ ]] || die "MCP_TOKEN must be 24+ characters of A-Z a-z 0-9 _ -"
[ "${#SCREEN_PASS}" -ge 12 ] || die "SCREEN_PASS must be at least 12 characters"

export SCREEN_USER="${SCREEN_USER:-admin}"
[[ "$SCREEN_USER" =~ ^[A-Za-z0-9_.-]+$ ]] || die "SCREEN_USER may only use A-Z a-z 0-9 _ . -"
export SCREEN_SIZE="${SCREEN_SIZE:-1440x900}"
[[ "$SCREEN_SIZE" =~ ^[0-9]{3,4}x[0-9]{3,4}$ ]] || die "SCREEN_SIZE must look like 1440x900"
export DOMAIN="${DOMAIN:-}"
[[ -z "$DOMAIN" || "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ ]] || die "DOMAIN must be a plain host name"

export DATA_DIR="${DATA_DIR:-/data}"
export RUN_DIR="${RUN_DIR:-/tmp/box}"
mkdir -p "$DATA_DIR/profile" "$DATA_DIR/output" "$DATA_DIR/caddy" "$RUN_DIR"
chmod 700 "$DATA_DIR/profile"
[ -w "$DATA_DIR/profile" ] || die "$DATA_DIR is not writable by uid $(id -u); fix the volume permissions (fsGroup 10001)"

# Site address: plain HTTP on :8080 behind an ingress/proxy, or real HTTPS when DOMAIN is set.
if [ -n "$DOMAIN" ]; then SITE="$DOMAIN"; else SITE=":8080"; fi
HASH="$(caddy hash-password --plaintext "$SCREEN_PASS")"
sed -e "s|__SITE__|$SITE|g" -e "s|__TOKEN__|$MCP_TOKEN|g" \
    -e "s|__SCREEN_USER__|$SCREEN_USER|g" -e "s|__SCREEN_HASH__|$HASH|g" \
    /opt/box/Caddyfile.template > "$RUN_DIR/Caddyfile"
caddy validate --config "$RUN_DIR/Caddyfile" --adapter caddyfile >/dev/null 2>&1 \
  || { caddy validate --config "$RUN_DIR/Caddyfile" --adapter caddyfile; die "Caddy config invalid"; }

BASE="${PUBLIC_URL:-}"
[ -z "$BASE" ] && [ -n "$DOMAIN" ] && BASE="https://$DOMAIN"
if [ -n "$BASE" ]; then
  BASE="${BASE%/}"
  export SCREEN_URL="$BASE/screen/vnc.html?path=screen/websockify&autoconnect=1&resize=scale"
  echo "browser-box ${BOX_NAME:-}: remote screen $SCREEN_URL (user $SCREEN_USER)"
  echo "browser-box ${BOX_NAME:-}: connector URL is $BASE/<MCP_TOKEN>/mcp"
fi
unset SCREEN_PASS HASH

exec supervisord -n -c /opt/box/supervisord.conf
