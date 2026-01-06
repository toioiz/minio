# Hardened MinIO on Alpine Linux

A security-hardened MinIO Docker image based on Alpine Linux with minimal attack surface and CVE scanning capabilities. **Compiles MinIO from source** since pre-built binaries are no longer available.

## Features

### Security Hardening Applied

| Hardening Measure | Description |
|-------------------|-------------|
| **Compiled from Source** | MinIO built from official GitHub source with Go 1.24+ |
| **Minimal Base Image** | Uses Alpine Linux 3.21 for smallest attack surface |
| **Non-root User** | Runs as dedicated `minio` user (UID/GID 1000) |
| **No Shell Access** | Shell disabled for all system accounts |
| **SUID/SGID Removed** | All setuid/setgid bits removed from binaries |
| **Minimal Packages** | Only essential packages installed |
| **Read-only Root FS** | Supports read-only root filesystem at runtime |
| **Health Checks** | Built-in health check endpoint |
| **Tini Init** | Proper signal handling with tini |
| **Static Binary** | CGO disabled for fully static binary |

### CVE Reduction Strategies

1. **Source compilation** - No dependency on pre-built binaries
2. **Latest Alpine packages** - Base image updated on every build
3. **Minimal dependencies** - Only ca-certificates, curl, tzdata, tini installed
4. **Multi-stage build** - Go toolchain and build tools not included in final image
5. **Static linking** - CGO_ENABLED=0 for minimal runtime dependencies
6. **Regular updates** - Easy to rebuild with `--no-cache`

## Quick Start

### Build the Image

```bash
# Build with default settings (uses latest tagged release)
docker build -t minio-hardened:latest .

# Build with specific MinIO version
docker build \
  --build-arg MINIO_VERSION=RELEASE.2025-01-20T14-49-07Z \
  --build-arg MC_VERSION=RELEASE.2025-01-11T00-25-50Z \
  -t minio-hardened:latest .

# Build for specific architecture
docker build \
  --build-arg TARGETARCH=arm64 \
  -t minio-hardened:arm64 .

# Build with no cache to get latest source
docker build --no-cache -t minio-hardened:latest .
```

### Finding Available Versions

Check the MinIO GitHub releases page for available versions:
- MinIO Server: https://github.com/minio/minio/releases
- MinIO Client: https://github.com/minio/mc/releases

### Run with Docker

```bash
# Basic run
docker run -d \
  --name minio \
  -p 9000:9000 \
  -p 9001:9001 \
  -e MINIO_ROOT_USER=admin \
  -e MINIO_ROOT_PASSWORD=supersecretpassword \
  -v minio-data:/data \
  minio-hardened:latest

# Hardened run (recommended for production)
docker run -d \
  --name minio \
  --read-only \
  --tmpfs /tmp:size=100M \
  --tmpfs /home/minio/.minio:size=50M \
  --cap-drop=ALL \
  --cap-add=CHOWN \
  --cap-add=SETGID \
  --cap-add=SETUID \
  --security-opt=no-new-privileges \
  -p 9000:9000 \
  -p 9001:9001 \
  -e MINIO_ROOT_USER=admin \
  -e MINIO_ROOT_PASSWORD=supersecretpassword \
  -v minio-data:/data \
  minio-hardened:latest
```

### Run with Docker Compose

```bash
# Create data directory
mkdir -p ./data

# Set credentials
export MINIO_ROOT_USER=admin
export MINIO_ROOT_PASSWORD=supersecretpassword
export MINIO_DATA_PATH=./data

# Start
docker-compose up -d

# View logs
docker-compose logs -f

# Stop
docker-compose down
```

## CVE Scanning

### Using the Scan Script

```bash
# Make scripts executable
chmod +x build-and-scan.sh scan-cves.sh

# Full build and scan
./build-and-scan.sh

# Scan only
./build-and-scan.sh scan

# Analyze existing reports
./build-and-scan.sh analyze

# Compare with official image
./build-and-scan.sh compare
```

### Manual Scanning with Trivy

```bash
# Install Trivy
# Ubuntu/Debian
sudo apt-get install trivy

# Alpine
apk add trivy

# macOS
brew install trivy

# Scan the image
trivy image minio-hardened:latest

# Generate JSON report
trivy image --format json --output report.json minio-hardened:latest

# Scan for specific severities only
trivy image --severity CRITICAL,HIGH minio-hardened:latest
```

## CVE Reduction Tips

### 1. Keep Base Image Updated

```dockerfile
# Always pull latest Alpine
FROM alpine:3.21

# Update all packages
RUN apk update && apk upgrade --no-cache
```

### 2. Use Latest MinIO Release

```bash
# Check latest release version
curl -s https://api.github.com/repos/minio/minio/releases/latest | grep tag_name

# Build with latest version
docker build \
  --build-arg MINIO_VERSION=RELEASE.2025-XX-XXTXX-XX-XXZ \
  -t minio-hardened:latest .
```

### 3. Remove Unnecessary Packages

```bash
# Check what's installed
docker run --rm minio-hardened:latest apk list --installed

# If you find unnecessary packages, add to Dockerfile:
RUN apk del --purge <package-name>
```

### 4. Use Specific Package Versions

```dockerfile
# Pin to specific versions with known-good security
RUN apk add --no-cache \
    ca-certificates=20240226-r0 \
    curl=8.9.1-r2
```

### 5. Regular Rebuilds

```bash
# Rebuild with no cache to get latest patches and source
docker build --no-cache -t minio-hardened:latest .

# Automate with CI/CD (example GitHub Actions)
# .github/workflows/build.yml
name: Build and Scan
on:
  schedule:
    - cron: '0 0 * * 0'  # Weekly
  push:
    branches: [main]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Get latest MinIO version
        id: minio_version
        run: |
          VERSION=$(curl -s https://api.github.com/repos/minio/minio/releases/latest | jq -r .tag_name)
          echo "version=$VERSION" >> $GITHUB_OUTPUT
      - name: Build
        run: |
          docker build \
            --build-arg MINIO_VERSION=${{ steps.minio_version.outputs.version }} \
            -t minio-hardened:latest .
      - name: Scan
        uses: aquasecurity/trivy-action@master
        with:
          image-ref: minio-hardened:latest
          severity: 'CRITICAL,HIGH'
          exit-code: '1'
```

### 6. Benefits of Source Compilation

Building from source provides several security advantages:
- **No supply chain risk** from pre-built binaries
- **Reproducible builds** with pinned Go version
- **Static binary** with CGO_ENABLED=0 reduces runtime dependencies
- **Version verification** via Git tags
- **Customization** - can apply patches if needed

## Configuration

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `MINIO_ROOT_USER` | minioadmin | Root username |
| `MINIO_ROOT_PASSWORD` | minioadmin | Root password |
| `MINIO_BROWSER` | on | Enable/disable web console |
| `MINIO_PROMETHEUS_AUTH_TYPE` | public | Prometheus metrics auth |

### Ports

| Port | Description |
|------|-------------|
| 9000 | S3 API endpoint |
| 9001 | Web console |

### Volumes

| Path | Description |
|------|-------------|
| `/data` | MinIO data storage |

## Security Recommendations

### Production Deployment Checklist

- [ ] Use strong, unique credentials
- [ ] Enable TLS with valid certificates
- [ ] Use secrets management (Docker secrets, Vault, etc.)
- [ ] Enable audit logging
- [ ] Configure network policies
- [ ] Set resource limits
- [ ] Use read-only root filesystem
- [ ] Drop all unnecessary capabilities
- [ ] Regular security scanning and updates
- [ ] Monitor container runtime behavior

### Network Security

```bash
# Create isolated network
docker network create --driver bridge minio-net

# Run with network isolation
docker run -d \
  --network minio-net \
  --name minio \
  minio-hardened:latest
```

### TLS Configuration

```bash
# Mount certificates
docker run -d \
  -v /path/to/certs:/root/.minio/certs \
  -e MINIO_SERVER_URL=https://minio.example.com:9000 \
  minio-hardened:latest
```

## File Structure

```
minio-hardened/
├── Dockerfile           # Hardened multi-stage Dockerfile
├── docker-compose.yml   # Production-ready compose file
├── build-and-scan.sh    # Automated build and CVE scan
├── scan-cves.sh         # Standalone CVE scanner
├── README.md            # This documentation
└── cve-reports/         # Generated scan reports (after scanning)
```

## Troubleshooting

### Common Issues

**Image won't start with read-only filesystem:**
```bash
# Add tmpfs mounts for writable directories
docker run --read-only \
  --tmpfs /tmp \
  --tmpfs /home/minio/.minio \
  minio-hardened:latest
```

**Permission denied errors:**
```bash
# Check volume ownership
docker run --rm minio-hardened:latest ls -la /data

# Fix ownership if needed
sudo chown -R 1000:1000 ./data
```

**Health check failing:**
```bash
# Check container logs
docker logs minio

# Test health endpoint manually
curl -sf http://localhost:9000/minio/health/live
```

## License

MinIO is licensed under GNU AGPLv3. This hardening configuration is provided as-is for security improvement purposes.

## References

- [MinIO Documentation](https://min.io/docs/minio/linux/index.html)
- [Alpine Linux Security](https://wiki.alpinelinux.org/wiki/Securing_Alpine_Linux)
- [Docker Security Best Practices](https://docs.docker.com/develop/security-best-practices/)
- [Trivy Scanner](https://aquasecurity.github.io/trivy/)
- [CIS Docker Benchmark](https://www.cisecurity.org/benchmark/docker)
