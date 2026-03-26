FROM python:3.12.9-bookworm AS builder

WORKDIR /app

COPY requirements.txt .

RUN pip install -r requirements.txt \
    --target /app/packages

-----------------------------------------------------------------------------------

FROM python:3.12.9-bookworm AS production

WORKDIR /app

ARG GIT_SHA=unknown \
    APP_VERSION=unknown

LABEL oci.opencontainers.image.version="${APP_VERSION}" \
      oci.opencontainers.image.revision="${GIT_SHA}"

# removing the suid and guid form the files
RUN find / -xdev -perm /6000 -exec chmod a-s {} + 2>/dev/null || true

RUN groupadd -r appusers \
    useradd -r -s /sbin/nologin -g appusers rajpal \
    chmod -R rajpal:appusers /app

COPY --from=builder --chown rajpal:appusers /app/packages /app/packages \
     --chown rajpal:appusers ./main.py .

EXPOSE 5000

USER rajpal

CMD ["python","main.py"]