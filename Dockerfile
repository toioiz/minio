# Hardened MinIO on Alpine Linux
# Based on security best practices for minimal attack surface
# Compiles MinIO from source using Go

# ==============================================================================
# Build stage - compile MinIO from source
# ==============================================================================
FROM golang:1.24-alpine AS builder

# MinIO release version - update this to get latest releases
# Check https://github.com/minio/minio/releases for available versions
ARG MINIO_VERSION=RELEASE.2025-01-20T14-49-07Z
ARG MC_VERSION=RELEASE.2025-01-11T00-25-50Z

# Build arguments for cross-compilation
ARG TARGETOS=linux
ARG TARGETARCH=amd64

# Install build dependencies
RUN apk add --no-cache \
    git \
    ca-certificates \
    make \
    bash

# Set Go environment for optimal static binary
ENV CGO_ENABLED=0 \
    GOOS=${TARGETOS} \
    GOARCH=${TARGETARCH} \
    GO111MODULE=on

# Build MinIO server from source
WORKDIR /build/minio
RUN git clone --depth 1 --branch ${MINIO_VERSION} https://github.com/minio/minio.git . && \
    # Build with version information embedded
    go build -trimpath -tags kqueue -ldflags "-s -w \
        -X github.com/minio/minio/cmd.Version=${MINIO_VERSION} \
        -X github.com/minio/minio/cmd.ReleaseTag=${MINIO_VERSION} \
        -X github.com/minio/minio/cmd.CommitID=$(git rev-parse HEAD) \
        -X github.com/minio/minio/cmd.ShortCommitID=$(git rev-parse --short HEAD)" \
        -o /build/minio-binary ./cmd/minio

# Build MinIO Client (mc) from source
WORKDIR /build/mc
RUN git clone --depth 1 --branch ${MC_VERSION} https://github.com/minio/mc.git . && \
    go build -trimpath -ldflags "-s -w" -o /build/mc-binary .

# Verify binaries were built
RUN ls -la /build/minio-binary /build/mc-binary && \
    /build/minio-binary --version || true

# ==============================================================================
# Production stage - Hardened Alpine base
# ==============================================================================
FROM alpine:3.21 AS production

# Labels for image metadata
LABEL maintainer="security@example.com" \
      description="Hardened MinIO on Alpine Linux" \
      version="1.0.0" \
      org.opencontainers.image.source="https://github.com/minio/minio" \
      org.opencontainers.image.vendor="Custom Hardened Build"

# Environment variables
ENV MINIO_UPDATE=off \
    MINIO_ACCESS_KEY_FILE=access_key \
    MINIO_SECRET_KEY_FILE=secret_key \
    MINIO_KMS_SECRET_KEY_FILE=kms_master_key \
    MINIO_PROMETHEUS_AUTH_TYPE=public \
    # Disable update checks
    MINIO_UPDATE_MINISIGN_PUBKEY="" \
    # Run in console mode
    MINIO_BROWSER=on

# ============================================================================
# HARDENING SECTION
# ============================================================================

# 1. Update and install only essential packages
RUN apk update && \
    apk upgrade --no-cache && \
    apk add --no-cache \
        ca-certificates \
        curl \
        tzdata \
        tini && \
    # 2. Remove unnecessary packages and files
    rm -rf /var/cache/apk/* \
           /tmp/* \
           /var/tmp/* \
           /usr/share/man \
           /usr/share/doc \
           /usr/share/info && \
    # 3. Remove shell access for system accounts
    sed -i -r 's#^(.*):[^:]*$#\1:/sbin/nologin#' /etc/passwd && \
    # 4. Remove unnecessary system users (keep only essential ones)
    # Keep: root, nobody
    for user in daemon adm lp sync shutdown halt mail news uucp operator games gopher ftp; do \
        deluser $user 2>/dev/null || true; \
    done && \
    # 5. Remove SUID/SGID bits from all files
    find / -type f \( -perm -4000 -o -perm -2000 \) -exec chmod a-s {} \; 2>/dev/null || true && \
    # 6. Remove cron jobs
    rm -rf /etc/crontabs /etc/periodic && \
    # 7. Remove unnecessary packages that could be attack vectors
    apk del --purge apk-tools 2>/dev/null || true

# 8. Create non-root user with specific UID/GID for security
RUN addgroup -g 1000 -S minio && \
    adduser -u 1000 -S -G minio -h /home/minio -s /sbin/nologin minio

# 9. Create required directories with proper permissions
RUN mkdir -p /data /home/minio/.minio /etc/minio && \
    chown -R minio:minio /data /home/minio /etc/minio && \
    chmod 750 /data /home/minio /etc/minio

# 10. Copy binaries from builder stage
COPY --from=builder --chown=minio:minio /build/minio-binary /usr/bin/minio
COPY --from=builder --chown=minio:minio /build/mc-binary /usr/bin/mc

# 11. Set proper permissions on binaries
RUN chmod 755 /usr/bin/minio /usr/bin/mc

# 12. Create healthcheck script
RUN echo '#!/bin/sh' > /usr/local/bin/healthcheck.sh && \
    echo 'curl -sf http://localhost:9000/minio/health/live || exit 1' >> /usr/local/bin/healthcheck.sh && \
    chmod 755 /usr/local/bin/healthcheck.sh && \
    chown minio:minio /usr/local/bin/healthcheck.sh

# 13. Harden file permissions
RUN chmod 700 /root && \
    chmod 644 /etc/passwd /etc/group && \
    # Make key system files immutable (where possible)
    chmod 400 /etc/shadow 2>/dev/null || true

# ============================================================================
# RUNTIME CONFIGURATION
# ============================================================================

# Switch to non-root user
USER minio
WORKDIR /home/minio

# Expose MinIO ports
# 9000 - API port
# 9001 - Console port
EXPOSE 9000 9001

# Data volume
VOLUME ["/data"]

# Health check
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD /usr/local/bin/healthcheck.sh

# Use tini as init system to properly handle signals
ENTRYPOINT ["/sbin/tini", "--"]

# Default command - runs MinIO server
CMD ["minio", "server", "/data", "--console-address", ":9001"]
