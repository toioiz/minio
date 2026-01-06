#!/bin/bash
# =============================================================================
# Build and Scan Script for Hardened MinIO
# Builds the image, scans for CVEs, and provides reduction recommendations
# =============================================================================

set -e

# Configuration
IMAGE_NAME="minio-hardened"
IMAGE_TAG="latest"
FULL_IMAGE="${IMAGE_NAME}:${IMAGE_TAG}"
REPORT_DIR="./cve-reports"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_header() {
    echo ""
    echo -e "${BLUE}=============================================================================="
    echo -e "  $1"
    echo -e "==============================================================================${NC}"
    echo ""
}

# Fetch latest MinIO version from GitHub
get_latest_versions() {
    print_header "Fetching Latest MinIO Versions"
    
    if command -v curl &> /dev/null && command -v jq &> /dev/null; then
        MINIO_VERSION=$(curl -s https://api.github.com/repos/minio/minio/releases/latest | jq -r .tag_name 2>/dev/null)
        MC_VERSION=$(curl -s https://api.github.com/repos/minio/mc/releases/latest | jq -r .tag_name 2>/dev/null)
        
        if [ -n "$MINIO_VERSION" ] && [ "$MINIO_VERSION" != "null" ]; then
            echo -e "${GREEN}✓ Latest MinIO Server: ${MINIO_VERSION}${NC}"
        else
            MINIO_VERSION="RELEASE.2025-01-20T14-49-07Z"
            echo -e "${YELLOW}! Using default MinIO version: ${MINIO_VERSION}${NC}"
        fi
        
        if [ -n "$MC_VERSION" ] && [ "$MC_VERSION" != "null" ]; then
            echo -e "${GREEN}✓ Latest MinIO Client: ${MC_VERSION}${NC}"
        else
            MC_VERSION="RELEASE.2025-01-11T00-25-50Z"
            echo -e "${YELLOW}! Using default MC version: ${MC_VERSION}${NC}"
        fi
    else
        MINIO_VERSION="RELEASE.2025-01-20T14-49-07Z"
        MC_VERSION="RELEASE.2025-01-11T00-25-50Z"
        echo -e "${YELLOW}! curl or jq not found, using default versions${NC}"
        echo -e "  MinIO: ${MINIO_VERSION}"
        echo -e "  MC: ${MC_VERSION}"
    fi
    
    export MINIO_VERSION MC_VERSION
}

# Step 1: Build the hardened image
build_image() {
    print_header "STEP 1: Building Hardened MinIO Image (from source)"
    
    # Get latest versions if not already set
    if [ -z "$MINIO_VERSION" ]; then
        get_latest_versions
    fi
    
    echo -e "${YELLOW}Building ${FULL_IMAGE}...${NC}"
    echo -e "  MinIO Version: ${MINIO_VERSION}"
    echo -e "  MC Version: ${MC_VERSION}"
    echo ""
    echo -e "${BLUE}Note: Building from source may take several minutes...${NC}"
    echo ""
    
    docker build \
        --no-cache \
        --build-arg MINIO_VERSION="${MINIO_VERSION}" \
        --build-arg MC_VERSION="${MC_VERSION}" \
        -t "${FULL_IMAGE}" \
        -f Dockerfile \
        .
    
    echo -e "${GREEN}✓ Image built successfully${NC}"
    
    # Show image size
    echo ""
    echo -e "${BLUE}Image Size:${NC}"
    docker images "${IMAGE_NAME}" --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}"
    
    # Verify MinIO version in built image
    echo ""
    echo -e "${BLUE}Verifying built MinIO version:${NC}"
    docker run --rm "${FULL_IMAGE}" minio --version || true
}

# Step 2: Install Trivy if needed
install_trivy() {
    print_header "STEP 2: Checking Trivy Installation"
    
    if ! command -v trivy &> /dev/null; then
        echo -e "${YELLOW}Installing Trivy...${NC}"
        
        # Try different installation methods
        if command -v apt-get &> /dev/null; then
            sudo apt-get update
            sudo apt-get install -y wget apt-transport-https gnupg lsb-release
            wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key | sudo apt-key add -
            echo "deb https://aquasecurity.github.io/trivy-repo/deb $(lsb_release -sc) main" | sudo tee /etc/apt/sources.list.d/trivy.list
            sudo apt-get update
            sudo apt-get install -y trivy
        elif command -v apk &> /dev/null; then
            sudo apk add trivy
        elif command -v brew &> /dev/null; then
            brew install trivy
        else
            echo -e "${YELLOW}Please install Trivy manually: https://aquasecurity.github.io/trivy/${NC}"
            return 1
        fi
    fi
    
    echo -e "${GREEN}✓ Trivy version: $(trivy --version | head -1)${NC}"
}

# Step 3: Scan the image
scan_image() {
    print_header "STEP 3: Scanning for CVEs"
    
    mkdir -p "${REPORT_DIR}"
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    
    echo -e "${YELLOW}Scanning ${FULL_IMAGE}...${NC}"
    echo ""
    
    # Run Trivy scan with table output
    trivy image \
        --severity CRITICAL,HIGH,MEDIUM,LOW \
        --format table \
        "${FULL_IMAGE}" | tee "${REPORT_DIR}/scan-${TIMESTAMP}.txt"
    
    # Generate JSON report for analysis
    trivy image \
        --format json \
        --output "${REPORT_DIR}/scan-${TIMESTAMP}.json" \
        "${FULL_IMAGE}"
    
    echo ""
    echo -e "${GREEN}✓ Reports saved to ${REPORT_DIR}/${NC}"
}

# Step 4: Analyze and provide recommendations
analyze_results() {
    print_header "STEP 4: Analysis and Recommendations"
    
    LATEST_REPORT=$(ls -t "${REPORT_DIR}"/scan-*.json 2>/dev/null | head -1)
    
    if [ -f "$LATEST_REPORT" ] && command -v jq &> /dev/null; then
        # Count vulnerabilities
        CRITICAL=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="CRITICAL")] | length' "$LATEST_REPORT" 2>/dev/null || echo "0")
        HIGH=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="HIGH")] | length' "$LATEST_REPORT" 2>/dev/null || echo "0")
        MEDIUM=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="MEDIUM")] | length' "$LATEST_REPORT" 2>/dev/null || echo "0")
        LOW=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="LOW")] | length' "$LATEST_REPORT" 2>/dev/null || echo "0")
        
        echo -e "${BLUE}CVE Summary:${NC}"
        echo -e "  ${RED}CRITICAL: $CRITICAL${NC}"
        echo -e "  ${YELLOW}HIGH:     $HIGH${NC}"
        echo -e "  ${BLUE}MEDIUM:   $MEDIUM${NC}"
        echo -e "  ${GREEN}LOW:      $LOW${NC}"
        echo ""
        
        # Show fixable vulnerabilities
        echo -e "${BLUE}Fixable Vulnerabilities (upgrade available):${NC}"
        jq -r '.Results[]?.Vulnerabilities[]? | select(.FixedVersion != null and .FixedVersion != "") | "  - \(.VulnerabilityID): \(.PkgName) \(.InstalledVersion) → \(.FixedVersion)"' "$LATEST_REPORT" 2>/dev/null | sort -u | head -15
        
        FIXABLE_COUNT=$(jq '[.Results[]?.Vulnerabilities[]? | select(.FixedVersion != null and .FixedVersion != "")] | length' "$LATEST_REPORT" 2>/dev/null || echo "0")
        
        echo ""
        echo -e "${GREEN}Total fixable: $FIXABLE_COUNT${NC}"
    fi
    
    echo ""
    echo -e "${BLUE}Recommendations to reduce CVEs:${NC}"
    echo ""
    echo "1. IMMEDIATE ACTIONS:"
    echo "   - Rebuild with --no-cache to pull latest Alpine packages"
    echo "   - Update specific packages: docker run --rm ${FULL_IMAGE} apk upgrade --no-cache"
    echo ""
    echo "2. DOCKERFILE IMPROVEMENTS:"
    echo "   - Add: RUN apk upgrade --no-cache && apk add --no-cache <packages>"
    echo "   - Remove any unnecessary packages"
    echo "   - Consider alpine:edge for latest security patches"
    echo ""
    echo "3. RUNTIME MITIGATIONS:"
    echo "   - Use --read-only flag"
    echo "   - Use --cap-drop=ALL"
    echo "   - Use --security-opt=no-new-privileges"
    echo "   - Apply seccomp/AppArmor profiles"
    echo ""
    echo "4. ONGOING MAINTENANCE:"
    echo "   - Schedule regular rebuilds (weekly/monthly)"
    echo "   - Monitor MinIO security advisories"
    echo "   - Subscribe to Alpine security announcements"
}

# Step 5: Compare with official MinIO image
compare_images() {
    print_header "STEP 5: Comparison with Official MinIO Image"
    
    OFFICIAL_IMAGE="minio/minio:latest"
    
    echo -e "${YELLOW}Pulling official MinIO image for comparison...${NC}"
    docker pull "${OFFICIAL_IMAGE}" 2>/dev/null || true
    
    echo ""
    echo -e "${BLUE}Image Size Comparison:${NC}"
    echo "-------------------------------------------"
    docker images --format "{{.Repository}}:{{.Tag}}\t{{.Size}}" | grep -E "(minio-hardened|minio/minio)" | column -t
    echo ""
    
    echo -e "${YELLOW}Scanning official image...${NC}"
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    trivy image --format json --output "${REPORT_DIR}/official-${TIMESTAMP}.json" "${OFFICIAL_IMAGE}" 2>/dev/null || true
    
    if command -v jq &> /dev/null; then
        OFFICIAL_CVES=$(jq '[.Results[]?.Vulnerabilities[]?] | length' "${REPORT_DIR}/official-${TIMESTAMP}.json" 2>/dev/null || echo "N/A")
        HARDENED_CVES=$(jq '[.Results[]?.Vulnerabilities[]?] | length' "$(ls -t ${REPORT_DIR}/scan-*.json | head -1)" 2>/dev/null || echo "N/A")
        
        echo ""
        echo -e "${BLUE}CVE Comparison:${NC}"
        echo "-------------------------------------------"
        echo -e "  Official MinIO: ${OFFICIAL_CVES} vulnerabilities"
        echo -e "  Hardened MinIO: ${HARDENED_CVES} vulnerabilities"
        
        if [ "$OFFICIAL_CVES" != "N/A" ] && [ "$HARDENED_CVES" != "N/A" ]; then
            DIFF=$((OFFICIAL_CVES - HARDENED_CVES))
            if [ "$DIFF" -gt 0 ]; then
                echo -e "  ${GREEN}Improvement: $DIFF fewer CVEs!${NC}"
            elif [ "$DIFF" -lt 0 ]; then
                echo -e "  ${YELLOW}Note: ${DIFF#-} more CVEs than official image${NC}"
            else
                echo -e "  ${BLUE}Same CVE count${NC}"
            fi
        fi
    fi
}

# Main execution
main() {
    print_header "Hardened MinIO Build and CVE Scan"
    
    echo "This script will:"
    echo "  1. Fetch latest MinIO version from GitHub"
    echo "  2. Build MinIO from source on hardened Alpine"
    echo "  3. Install Trivy (if needed)"
    echo "  4. Scan for vulnerabilities"
    echo "  5. Analyze and provide recommendations"
    echo "  6. Compare with official MinIO image"
    echo ""
    
    get_latest_versions
    build_image
    install_trivy
    scan_image
    analyze_results
    compare_images
    
    print_header "Build and Scan Complete!"
    
    echo -e "Next steps:"
    echo -e "  1. Review CVE reports in ${REPORT_DIR}/"
    echo -e "  2. Apply recommendations to reduce CVEs"
    echo -e "  3. Run with: docker-compose up -d"
    echo -e "  4. Access MinIO Console: http://localhost:9001"
    echo ""
}

# Handle command line arguments
case "${1:-}" in
    build)
        get_latest_versions
        build_image
        ;;
    scan)
        install_trivy
        scan_image
        ;;
    analyze)
        analyze_results
        ;;
    compare)
        compare_images
        ;;
    versions)
        get_latest_versions
        ;;
    *)
        main
        ;;
esac
