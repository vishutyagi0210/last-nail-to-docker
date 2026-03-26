# syntax=docker/dockerfile:1.7

# ── STAGE 1: BUILDER ─────────────────────────────────────────────────────────
FROM python:3.12.9-bookworm AS builder

WORKDIR /build

COPY requirements.txt .

RUN pip install \
    --no-cache-dir \
    --require-hashes \
    --target /build/packages \
    -r requirements.txt


# ── STAGE 2: PRODUCTION ──────────────────────────────────────────────────────
FROM python:3.12.9-slim-bookworm AS production

ARG GIT_SHA=unknown
ARG APP_VERSION=unknown

LABEL org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.version="${APP_VERSION}"

WORKDIR /app

# Strip setuid/setgid bits — blocks privilege escalation via system binaries
RUN find / -xdev -perm /6000 -exec chmod a-s {} + 2>/dev/null || true

RUN groupadd -r appusers \
    && useradd -r -g appusers -s /sbin/nologin rajpal \
    && chown -R rajpal:appusers /app

COPY --from=builder --chown=rajpal:appusers /build/packages /app/packages
COPY --chown=rajpal:appusers main.py .

ENV PYTHONPATH=/app/packages \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONFAULTHANDLER=1

EXPOSE 5000

USER rajpal

CMD ["python", "main.py"]