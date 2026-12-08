# Browser box: an always-on, logged-in Chrome that AI agents drive over MCP,
# with a password-protected remote screen and login alerts.
ARG BASE_IMAGE=ubuntu:24.04
FROM caddy:2 AS caddy
FROM node:22-bookworm-slim AS node

FROM ${BASE_IMAGE}
ARG MCP_VERSION=0.0.86
# Optional mirror for the Chromium download (Playwright's own setting).
ARG PLAYWRIGHT_DOWNLOAD_HOST=
ENV DEBIAN_FRONTEND=noninteractive \
    PLAYWRIGHT_BROWSERS_PATH=/opt/box/browsers \
    TZ=UTC \
    LANG=C.UTF-8

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl tini tzdata supervisor \
      tigervnc-standalone-server openbox novnc websockify \
      fonts-noto-core fonts-noto-cjk fonts-noto-color-emoji \
 && rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx
COPY --from=caddy /usr/bin/caddy /usr/bin/caddy

# Playwright MCP + Chromium. An optional build secret "ca_cert" lets this step
# work behind a TLS-inspecting proxy; it is not kept in the image.
WORKDIR /opt/box/app
RUN --mount=type=secret,id=ca_cert,required=false \
    if [ -s /run/secrets/ca_cert ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca_cert; fi \
 && echo '{"name":"browser-box","private":true}' > package.json \
 && npm install --omit=dev --no-audit --no-fund "@playwright/mcp@${MCP_VERSION}" \
 && node node_modules/playwright/cli.js install-deps chromium \
 && node node_modules/playwright/cli.js install --no-shell chromium \
 && npm cache clean --force \
 && rm -rf /var/lib/apt/lists/* /root/.npm \
 && chmod -R a+rX /opt/box

RUN groupadd --gid 10001 box \
 && useradd --uid 10001 --gid 10001 --home-dir /home/box --create-home --shell /usr/sbin/nologin box \
 && mkdir -p /data && chown box:box /data

COPY --chmod=755 rootfs/opt/box/bin/ /opt/box/bin/
COPY --chmod=644 rootfs/opt/box/Caddyfile.template rootfs/opt/box/supervisord.conf /opt/box/

USER box
WORKDIR /data
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s CMD curl -fsS http://127.0.0.1:8080/healthz || exit 1
ENTRYPOINT ["/usr/bin/tini", "--", "/opt/box/bin/entrypoint.sh"]
