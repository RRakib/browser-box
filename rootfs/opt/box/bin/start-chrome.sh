#!/bin/bash
# Starts Chromium on the virtual screen with the saved profile.
# The control port (CDP) listens on 127.0.0.1 only; Caddy is the only way in.
set -euo pipefail

export DISPLAY="${DISPLAY:-:99}"
PROFILE_DIR="${DATA_DIR:-/data}/profile"
SIZE="${SCREEN_SIZE:-1440x900}"
BROWSERS_DIR="${PLAYWRIGHT_BROWSERS_PATH:-/opt/box/browsers}"

CHROME="${CHROME_PATH:-}"
if [ -z "$CHROME" ]; then
  CHROME="$(ls -d "$BROWSERS_DIR"/chromium-*/chrome-linux*/chrome 2>/dev/null | sort -V | tail -n1 || true)"
fi
[ -x "$CHROME" ] || { echo "Chromium not found (looked in $BROWSERS_DIR)" >&2; exit 1; }

# Wait for the virtual screen (TigerVNC) to be up.
for _ in $(seq 1 30); do [ -e "/tmp/.X11-unix/X${DISPLAY#:}" ] && break; sleep 1; done

mkdir -p "$PROFILE_DIR"
# A crash or a pod move can leave lock files that stop Chrome reopening the profile.
rm -f "$PROFILE_DIR"/Singleton{Lock,Cookie,Socket}

# shellcheck disable=SC2054  # commas are inside flag values
ARGS=(
  --user-data-dir="$PROFILE_DIR"
  --remote-debugging-address=127.0.0.1
  --remote-debugging-port=9222
  --no-first-run
  --no-default-browser-check
  --disable-dev-shm-usage
  --disable-features=Translate,MediaRouter
  --password-store=basic
  --lang="${CHROME_LANG:-en-US}"
  --window-position=0,0
  --window-size="${SIZE/x/,}"
  --start-maximized
)
# Chrome's sandbox needs kernel features most container platforms block.
# The container itself is the isolation boundary; set CHROME_SANDBOX=true where it works.
[ "${CHROME_SANDBOX:-false}" = "true" ] || ARGS+=(--no-sandbox)
# shellcheck disable=SC2206
[ -n "${CHROME_EXTRA_ARGS:-}" ] && ARGS+=(${CHROME_EXTRA_ARGS})

exec "$CHROME" "${ARGS[@]}" about:blank
