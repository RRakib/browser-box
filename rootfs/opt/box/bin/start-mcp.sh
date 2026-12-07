#!/bin/bash
# Starts Playwright MCP once Chrome's control port answers. Listens on 127.0.0.1 only.
set -euo pipefail
for _ in $(seq 1 60); do
  curl -sf http://127.0.0.1:9222/json/version >/dev/null && break
  sleep 1
done
curl -sf http://127.0.0.1:9222/json/version >/dev/null || { echo "Chrome control port not answering" >&2; exit 1; }
# shellcheck disable=SC2086
exec /usr/local/bin/node /opt/box/app/node_modules/@playwright/mcp/cli.js \
  --cdp-endpoint http://127.0.0.1:9222 \
  --host 127.0.0.1 --port 8931 \
  --output-dir "${DATA_DIR:-/data}/output" \
  --image-responses allow \
  ${MCP_EXTRA_ARGS:-}
