# Production Docker Structure — Dockerfile & Compose

---

## Dockerfile

```dockerfile
# syntax=docker/dockerfile:1.7

# ── STAGE 1: BUILDER ──────────────────────────────────────────────────────────
FROM <lang>:<version>-<distro> AS builder   # full image — has all build tools

WORKDIR /build

COPY <dependency-file> .                    # requirements.txt / package.json / go.mod

RUN <install-deps> \                        # pip install / npm ci / go mod download
    --no-cache \
    --target /build/packages                # isolate deps for clean copy to stage 2


# ── STAGE 2: PRODUCTION ───────────────────────────────────────────────────────
FROM <lang>:<version>-slim-<distro> AS production   # slim — runtime only, ~50MB

ARG GIT_SHA=unknown
ARG APP_VERSION=unknown

LABEL org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.version="${APP_VERSION}"

WORKDIR /app

RUN find / -xdev -perm /6000 -exec chmod a-s {} + 2>/dev/null || true   # strip setuid bits

RUN groupadd -r appusers \
    && useradd -r -g appusers -s /sbin/nologin <user> \
    && chown -R <user>:appusers /app

COPY --from=builder --chown=<user>:appusers /build/packages  /app/packages
COPY --chown=<user>:appusers <entrypoint-file> .

ENV <RUNTIME_ENV_VARS>

EXPOSE <port>

USER <user>

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD <health-check-command>

CMD ["<runtime>", "<entrypoint>"]          # exec form — not shell form
```

---

### Dockerfile Rules

| # | Rule |
|---|---|
| 1 | **Always** use two stages — builder for deps, slim for runtime |
| 2 | Stage 1 uses full image so you never need `apt-get install gcc` manually |
| 3 | Stage 2 uses slim — compiler, pip, build tools never reach production |
| 4 | `COPY <deps-file>` before `COPY <code>` — preserves layer cache |
| 5 | `--no-cache` on package installs — no bloat stored in image layers |
| 6 | `--require-hashes` — rejects tampered packages (supply chain protection) |
| 7 | Strip setuid bits — blocks privilege escalation via system binaries |
| 8 | Non-root user with `/sbin/nologin` — cannot escalate, cannot SSH |
| 9 | `--chown` on `COPY` — never run a separate `RUN chown` (wastes a layer) |
| 10 | `HEALTHCHECK` in image — orchestrator knows app state, not just process state |
| 11 | `CMD` in exec form `["runtime", "file"]` — PID 1 = your app, signals work correctly |
| 12 | Only 2 labels needed — `revision` (git SHA) and `version` (semver) |

---
---

## Docker Compose

```yaml
###############################################################################
# Setup:
#   mkdir -p ./secrets
#   openssl rand -base64 32 > ./secrets/<secret-name>
#   chmod 600 ./secrets/*
###############################################################################

services:

  <database>:
    image: <image>:<version>-<distro>        # never 'latest'
    container_name: <name>
    restart: unless-stopped
    environment:
      <ENV_VAR>_FILE: /run/secrets/<secret>  # _FILE suffix — reads from file, not plaintext
    secrets:
      - <secret>
    volumes:
      - <named-volume>:/var/lib/<db>/data
    networks:
      - backend
    healthcheck:
      test: ["CMD-SHELL", "<db-ready-check>"]
      interval: 10s
      timeout: 5s
      retries: 5
      start_period: 30s                      # grace period — db takes time on first init
    security_opt:
      - no-new-privileges:true
    read_only: true
    tmpfs:
      - /tmp:mode=1777,size=64m
      - /run/<db>:mode=0755                  # socket dir — only what db needs to write
    pids_limit: 100
    deploy:
      resources:
        limits:
          cpus: '<n>'
          memory: <n>M


  <cache>:
    image: <image>:<version>-<distro>
    container_name: <name>
    restart: unless-stopped
    command: >
      sh -c '<cache-server>
      --requirepass "$$(cat /run/secrets/<secret>)"
      --maxmemory <n>mb
      --maxmemory-policy allkeys-lru
      --protected-mode yes'
    secrets:
      - <secret>
    volumes:
      - <named-volume>:/data
    networks:
      - backend
    healthcheck:
      test: ["CMD-SHELL", "<cache-cli> -a $$(cat /run/secrets/<secret>) ping | grep PONG"]
      interval: 10s
      timeout: 3s
      retries: 5
      start_period: 10s
    security_opt:
      - no-new-privileges:true
    read_only: true
    tmpfs:
      - /tmp:mode=1777,size=32m
    pids_limit: 100
    deploy:
      resources:
        limits:
          cpus: '<n>'
          memory: <n>M


  <app>:
    build:
      context: .
      dockerfile: Dockerfile
      target: production                     # explicitly target prod stage
      args:
        GIT_SHA: ${GIT_SHA:-unknown}
        APP_VERSION: ${APP_VERSION:-0.0.0}
    image: <app-name>:${APP_VERSION:-dev}
    container_name: <name>
    restart: unless-stopped
    init: true                               # tini as PID 1 — signal forwarding + zombie reaping
    environment:
      <SERVICE>_HOST: <service-name>
      <SECRET>_FILE: /run/secrets/<secret>   # never pass secrets as plain env vars
    secrets:
      - <secret>
    networks:
      - backend
    ports:
      - "127.0.0.1:<host-port>:<container-port>"   # bind to localhost — not 0.0.0.0
    depends_on:
      <database>:
        condition: service_healthy
      <cache>:
        condition: service_healthy
    healthcheck:
      test: ["CMD", "<health-check-command>"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 15s
    security_opt:
      - no-new-privileges:true
    read_only: true
    tmpfs:
      - /tmp:mode=1777,size=64m
    pids_limit: 100
    deploy:
      resources:
        limits:
          cpus: '<n>'
          memory: <n>M


networks:
  backend:
    driver: bridge                           # isolated — services only talk via service-name DNS


volumes:
  <volume-name>:


secrets:
  <secret-name>:
    file: ./secrets/<secret-name>
```

---

### Compose Rules

| # | Rule |
|---|---|
| 1 | **Never** use `latest` — pin to exact `version-distro` (e.g. `7.4.2-bookworm`) |
| 2 | Use `<ENV>_FILE` suffix for secrets — never pass credentials as plain env vars |
| 3 | Declare all secrets under `secrets:` — Compose mounts them at `/run/secrets/` |
| 4 | `restart: unless-stopped` on every service — auto-recovery without full orchestration |
| 5 | `init: true` on app — injects tini, your app gets signals correctly on `docker stop` |
| 6 | `read_only: true` + `tmpfs` — immutable FS, writable only where explicitly needed |
| 7 | `no-new-privileges:true` — blocks setuid escalation at kernel level |
| 8 | `pids_limit: 100` — fork bomb mitigation |
| 9 | `deploy.resources.limits` — one container can't starve the host (DoS protection) |
| 10 | `depends_on: condition: service_healthy` — app waits for db to be *ready*, not just started |
| 11 | `start_period` in healthchecks — prevents false unhealthy during container init |
| 12 | Port as `127.0.0.1:<port>:<port>` — never `0.0.0.0`, let your reverse proxy handle external |
| 13 | Custom named network (`backend`) — containers isolated from Docker's default bridge |
| 14 | `target: production` in build — never accidentally ship your builder stage |
| 15 | Pass `GIT_SHA` + `APP_VERSION` as build args — every image traceable to a commit |

---

## The Mental Model

```
Host
└── Docker Network (backend — isolated bridge)
    ├── postgres   → read-only FS, secret-file auth, no public port
    ├── redis      → read-only FS, password-protected, no public port
    └── python-app → read-only FS, 127.0.0.1 only, talks to db+cache via DNS
                         ↑
                    reverse proxy (nginx/caddy) handles external traffic
```

**Image build flow:**
```
Stage 1 (full)          Stage 2 (slim)
──────────────          ──────────────
gcc, build tools   →    /build/packages  (deps only)
pip, compilers     →    main.py          (source only)
cache, temp files  →    ENV vars
                        non-root user
                        HEALTHCHECK
[thrown away]           [this ships]
```
