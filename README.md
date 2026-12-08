# browser-box

An always-on, logged-in Chrome that AI agents drive over MCP, so agent work that needs a browser keeps running when your own computer is off.

- **Connector:** Playwright MCP at a secret URL. Add it to Claude (Settings → Connectors → Add custom connector) or any MCP client.
- **Remote screen:** watch the agent or log in to sites from any browser, password-protected (noVNC).
- **Login alerts:** a daily check reads each site's session cookie and pushes an ntfy alert if a site logged out or Chrome is down.
- **Persistent profile:** logins live on a volume and survive restarts and redeploys.
- **One box = one Chrome profile = one set of logins.** Run as many boxes as you have agents or account sets.

```
MCP client ──HTTPS──▶ ingress/Caddy ──/<token>/mcp──▶ Playwright MCP ──CDP──▶ Chrome (saved profile on /data)
You        ──HTTPS──▶ ingress/Caddy ──/screen (pwd)──▶ noVNC ──VNC──────────▶ same Chrome screen
login-check (daily) ─▶ reads cookies over CDP ─▶ ntfy push
```

Only port 8080 (and 8443 in HTTPS mode) is exposed. Chrome's control port, VNC and the MCP server listen on 127.0.0.1 inside the container. No access log is kept, because it would record the token.

## Deploy on Kubernetes (Helm)

```bash
# one release per box
helm upgrade --install social ./helm/browser-box \
  -n browser-boxes --create-namespace -f examples/social.values.yaml

# get the secrets (generated on first install, kept on upgrades)
kubectl -n browser-boxes get secret social-browser-box -o jsonpath='{.data.MCP_TOKEN}' | base64 -d; echo
kubectl -n browser-boxes get secret social-browser-box -o jsonpath='{.data.SCREEN_PASS}' | base64 -d; echo
```

- Screen: `https://<host>/screen/vnc.html?path=screen/websockify&autoconnect=1&resize=scale`
- Connector (secret): `https://<host>/<MCP_TOKEN>/mcp`

Needs an ingress controller with TLS (e.g. nginx + cert-manager) and a storage class for a 5 Gi `ReadWriteOnce` volume. The chart runs exactly one replica with the `Recreate` strategy (two Chromes on one profile would corrupt it), as non-root uid 10001, with all capabilities dropped, a memory-backed `/dev/shm` and a 45 s shutdown grace period so Chrome can save cookies.

Key values (see `helm/browser-box/values.yaml`):

| Value | Default | Meaning |
|---|---|---|
| `image.repository` | `ghcr.io/rrakib/browser-box` | where you pushed the image |
| `box.name` | release name | label in alert titles |
| `box.loginChecks` | `""` | `Name=domain:cookie,...` sites to watch |
| `box.ntfyUrl` | `""` | `https://ntfy.sh/<random-topic>`; empty = log only |
| `box.timezone` / `box.checkAt` | `UTC` / `18:00` | daily check time, or `off` |
| `box.mcpExtraArgs` | `""` | extra Playwright MCP flags (e.g. `--caps vision`) |
| `secrets.existingSecret` | `""` | your own Secret with `MCP_TOKEN`, `SCREEN_PASS` (opt. `NTFY_TOKEN`) |
| `persistence.storageClass` / `size` | cluster default / `5Gi` | profile volume |
| `resources` | 1.5 Gi request, 3 Gi limit | Chrome with a few heavy tabs |
| `ingress.*` | disabled | `className`, `host`, `annotations`, `tls` |

The Secret and the volume carry `helm.sh/resource-policy: keep`, so uninstalling a release doesn't delete its logins or token. Delete them by hand when a box is retired.

## Deploy with Docker (VPS, home PC, NAS)

```bash
cp .env.example .env      # fill in MCP_TOKEN, SCREEN_PASS, LOGIN_CHECKS, NTFY_URL...
docker compose up -d
```

- **Own HTTPS:** set `DOMAIN=box.example.com` (DNS pointing at the machine), `HTTP_PORT=80`, `HTTPS_PORT=443`. Caddy gets a Let's Encrypt certificate and keeps it in the volume.
- **Behind your own proxy:** leave `DOMAIN` empty, proxy to port 8080, set `PUBLIC_URL` so alerts link to the screen.

## Settings (environment)

| Variable | Required | Meaning |
|---|---|---|
| `MCP_TOKEN` | yes | 24+ chars `[A-Za-z0-9_-]`, the secret path of the connector URL |
| `SCREEN_PASS` | yes | 12+ chars, remote screen password |
| `SCREEN_USER` | | default `admin` |
| `DOMAIN` | | serve HTTPS directly (ports 8080→80, 8443→443) |
| `PUBLIC_URL` | | public base URL when behind a proxy (used in alert links) |
| `BOX_NAME` | | label in alert titles |
| `LOGIN_CHECKS` | | `X=x.com:auth_token,Facebook=facebook.com:c_user,LinkedIn=linkedin.com:li_at` |
| `CHECK_AT`, `TZ` | | daily check time (`HH:MM` or `off`) and time zone |
| `NTFY_URL`, `NTFY_TOKEN` | | alert topic URL; token for protected ntfy servers |
| `SCREEN_SIZE` | | default `1440x900` |
| `CHROME_SANDBOX` | | `false` (default) adds `--no-sandbox`; see Security |
| `CHROME_EXTRA_ARGS`, `MCP_EXTRA_ARGS` | | extra flags |

Common session cookies: X `x.com:auth_token` · Facebook `facebook.com:c_user` · LinkedIn `linkedin.com:li_at` · Instagram `instagram.com:sessionid` · Reddit `reddit.com:reddit_session` · GitHub `github.com:user_session`.

## Day to day

- **A site logged out:** open the remote screen, log in again. Wait about a minute before restarting the box (Chrome saves cookies every ~30 s; a normal stop also saves them).
- **Run the login check now:** `kubectl exec deploy/<release>-browser-box -- node /opt/box/bin/check-logins.mjs` (or `docker exec <name> ...`)
- **Process status:** `... exec ... supervisorctl -c /opt/box/supervisord.conf status`
- **Restart Chrome only:** `... exec ... supervisorctl -c /opt/box/supervisord.conf restart chrome mcp`
- **Rotate the connector URL:** change `MCP_TOKEN` (Helm: `--set secrets.mcpToken=...`, or edit the Secret and restart), then update the URL in your MCP client.

## Build the image

GitHub Actions (`.github/workflows/image.yml`) builds amd64 + arm64 and pushes to `ghcr.io/<owner>/browser-box` on pushes to `main` and on `v*` tags. Locally:

```bash
docker build -t browser-box .
# behind a TLS-inspecting proxy:  --secret id=ca_cert,src=/path/to/ca.crt
# Chromium mirror:                --build-arg PLAYWRIGHT_DOWNLOAD_HOST=https://mirror.example
```

Pinned: Playwright MCP `0.0.86` (`--build-arg MCP_VERSION=...` to change). Rebuild monthly to pick up Chromium and Ubuntu security fixes.

## Security

- The connector URL **is** the key to every account logged in on that box. Paste it only into your MCP client's settings. Rotate it if it leaks.
- Anyone with access to the volume, the Secret, or `kubectl exec` on the namespace can use the logged-in sessions. Put boxes in their own namespace with tight RBAC.
- Chrome's own sandbox is off by default because most container platforms block the kernel features it needs. The container (non-root, no capabilities, seccomp `RuntimeDefault`) is the isolation boundary. Where the sandbox works, set `CHROME_SANDBOX=true`.
- The browser runs from a datacenter IP. Some sites (LinkedIn especially) are strict about logins from servers: log in through the remote screen, approve any new-device check, and keep agent activity human-paced.
- The bundled Chromium is Playwright's "Chrome for Testing" build. Its "for automated testing" banner is cosmetic.

## Layout

| Path | Role |
|---|---|
| `Dockerfile` | Ubuntu 24.04 + Node 22 + Caddy + Playwright MCP + Chromium |
| `rootfs/opt/box/bin/entrypoint.sh` | validates settings, writes Caddy config, starts supervisord |
| `rootfs/opt/box/bin/start-chrome.sh` | Chrome on the virtual screen, saved profile, local-only control port |
| `rootfs/opt/box/bin/start-mcp.sh` | Playwright MCP over CDP, local-only |
| `rootfs/opt/box/bin/check-logins.mjs` | cookie-based login check + ntfy alert, once or daily |
| `rootfs/opt/box/Caddyfile.template` | secret connector path, password-protected screen, `/healthz`, 404 elsewhere |
| `rootfs/opt/box/supervisord.conf` | TigerVNC (virtual screen + VNC), openbox, Chrome, noVNC, MCP, Caddy, login check |
| `helm/browser-box/` | Kubernetes chart, one release per box |
| `docker-compose.yml`, `.env.example` | plain Docker |
| `examples/` | values for a social-media box and a no-login agent box |

## License

MIT, see [LICENSE](LICENSE).
