#!/bin/bash
# =============================================================================
# CVE Scanner for Hardened MinIO Docker Image
# Uses Trivy for vulnerability scanning
# =============================================================================

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

IMAGE_NAME="${1:-minio-hardened:latest}"
REPORT_DIR="./cve-reports"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

echo -e "${BLUE}==============================================================================${NC}"
echo -e "${BLUE}  CVE Scanner for Docker Images${NC}"
echo -e "${BLUE}==============================================================================${NC}"
echo ""

# Check if Trivy is installed
check_trivy() {
    if ! command -v trivy &> /dev/null; then
        echo -e "${YELLOW}Trivy not found. Installing...${NC}"
        
        # Detect OS and install Trivy
        if [ -f /etc/alpine-release ]; then
            apk add --no-cache trivy
        elif [ -f /etc/debian_version ]; then
            sudo apt-get update
            sudo apt-get install -y wget apt-transport-https gnupg lsb-release
            wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key | sudo apt-key add -
            echo "deb https://aquasecurity.github.io/trivy-repo/deb $(lsb_release -sc) main" | sudo tee /etc/apt/sources.list.d/trivy.list
            sudo apt-get update
            sudo apt-get install -y trivy
        else
            echo -e "${RED}Unable to install Trivy automatically. Please install manually.${NC}"
            echo "Visit: https://aquasecurity.github.io/trivy/latest/getting-started/installation/"
            exit 1
        fi
    fi
    echo -e "${GREEN}✓ Trivy is available${NC}"
}

# Create report directory
setup_reports() {
    mkdir -p "$REPORT_DIR"
    echo -e "${GREEN}✓ Report directory created: $REPORT_DIR${NC}"
}

# Scan for vulnerabilities
scan_image() {
    local image="$1"
    
    echo ""
    echo -e "${BLUE}Scanning image: ${image}${NC}"
    echo -e "${BLUE}----------------------------------------------------------------------${NC}"
    
    # Summary scan (console output)
    echo -e "\n${YELLOW}=== Vulnerability Summary ===${NC}"
    trivy image --severity CRITICAL,HIGH,MEDIUM,LOW --no-progress "$image" 2>/dev/null || true
    
    # Generate detailed JSON report
    echo -e "\n${YELLOW}Generating detailed reports...${NC}"
    
    # JSON report for programmatic analysis
    trivy image --format json --output "${REPORT_DIR}/cve-report-${TIMESTAMP}.json" "$image" 2>/dev/null || true
    
    # Table format report
    trivy image --format table --output "${REPORT_DIR}/cve-report-${TIMESTAMP}.txt" "$image" 2>/dev/null || true
    
    # SARIF format for CI/CD integration
    trivy image --format sarif --output "${REPORT_DIR}/cve-report-${TIMESTAMP}.sarif" "$image" 2>/dev/null || true
    
    echo -e "${GREEN}✓ Reports generated in ${REPORT_DIR}/${NC}"
}

# Count CVEs by severity
count_cves() {
    local json_report="${REPORT_DIR}/cve-report-${TIMESTAMP}.json"
    
    if [ -f "$json_report" ]; then
        echo ""
        echo -e "${BLUE}=== CVE Count by Severity ===${NC}"
        
        # Parse JSON and count vulnerabilities
        if command -v jq &> /dev/null; then
            CRITICAL=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="CRITICAL")] | length' "$json_report" 2>/dev/null || echo "0")
            HIGH=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="HIGH")] | length' "$json_report" 2>/dev/null || echo "0")
            MEDIUM=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="MEDIUM")] | length' "$json_report" 2>/dev/null || echo "0")
            LOW=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="LOW")] | length' "$json_report" 2>/dev/null || echo "0")
            UNKNOWN=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity=="UNKNOWN")] | length' "$json_report" 2>/dev/null || echo "0")
            
            echo -e "  ${RED}CRITICAL: $CRITICAL${NC}"
            echo -e "  ${YELLOW}HIGH:     $HIGH${NC}"
            echo -e "  ${BLUE}MEDIUM:   $MEDIUM${NC}"
            echo -e "  ${GREEN}LOW:      $LOW${NC}"
            echo -e "  UNKNOWN:  $UNKNOWN"
            
            TOTAL=$((CRITICAL + HIGH + MEDIUM + LOW + UNKNOWN))
            echo ""
            echo -e "  ${BLUE}TOTAL:    $TOTAL${NC}"
            
            # Return exit code based on severity
            if [ "$CRITICAL" -gt 0 ]; then
                echo ""
                echo -e "${RED}⚠ WARNING: Critical vulnerabilities found!${NC}"
                return 1
            elif [ "$HIGH" -gt 0 ]; then
                echo ""
                echo -e "${YELLOW}⚠ WARNING: High severity vulnerabilities found!${NC}"
                return 0
            fi
        else
            echo "Install jq for detailed CVE counting"
        fi
    fi
}

# Compare with baseline
compare_with_baseline() {
    local image="$1"
    local baseline_image="${2:-alpine:3.21}"
    
    echo ""
    echo -e "${BLUE}=== Comparison with Base Image ===${NC}"
    echo -e "Comparing ${image} against ${baseline_image}"
    echo ""
    
    # Scan baseline
    echo -e "${YELLOW}Scanning baseline image: ${baseline_image}${NC}"
    trivy image --format json --output "${REPORT_DIR}/baseline-${TIMESTAMP}.json" "$baseline_image" 2>/dev/null || true
    
    if command -v jq &> /dev/null; then
        BASELINE_TOTAL=$(jq '[.Results[]?.Vulnerabilities[]?] | length' "${REPORT_DIR}/baseline-${TIMESTAMP}.json" 2>/dev/null || echo "0")
        HARDENED_TOTAL=$(jq '[.Results[]?.Vulnerabilities[]?] | length' "${REPORT_DIR}/cve-report-${TIMESTAMP}.json" 2>/dev/null || echo "0")
        
        echo ""
        echo -e "  Baseline (${baseline_image}):  $BASELINE_TOTAL CVEs"
        echo -e "  Hardened (${image}):           $HARDENED_TOTAL CVEs"
        
        DIFF=$((BASELINE_TOTAL - HARDENED_TOTAL))
        if [ "$DIFF" -gt 0 ]; then
            echo -e "  ${GREEN}Reduction: $DIFF fewer CVEs${NC}"
        elif [ "$DIFF" -lt 0 ]; then
            echo -e "  ${YELLOW}Increase: ${DIFF#-} more CVEs (likely due to additional packages)${NC}"
        else
            echo -e "  ${BLUE}No change in CVE count${NC}"
        fi
    fi
}

# Generate recommendations
generate_recommendations() {
    local json_report="${REPORT_DIR}/cve-report-${TIMESTAMP}.json"
    
    echo ""
    echo -e "${BLUE}=== Recommendations to Reduce CVEs ===${NC}"
    echo ""
    
    cat << 'EOF'
1. UPDATE BASE IMAGE
   - Use the latest Alpine version (alpine:edge for bleeding edge)
   - Regularly rebuild with --no-cache to get latest patches

2. MINIMIZE PACKAGES
   - Review if all installed packages are necessary
   - Use multi-stage builds to exclude build dependencies

3. PACKAGE-SPECIFIC FIXES
   - Check if vulnerable packages can be updated individually:
     apk upgrade --no-cache <package-name>

4. ALTERNATIVE APPROACHES
   - Consider using distroless images for minimal attack surface
   - Use scratch images with statically compiled binaries

5. RUNTIME MITIGATIONS
   - Enable read-only root filesystem: --read-only
   - Drop all capabilities: --cap-drop=ALL
   - Use seccomp profiles
   - Run with --security-opt=no-new-privileges

EOF
    
    # List fixable vulnerabilities
    if [ -f "$json_report" ] && command -v jq &> /dev/null; then
        echo -e "${YELLOW}Fixable Vulnerabilities:${NC}"
        jq -r '.Results[]?.Vulnerabilities[]? | select(.FixedVersion != null and .FixedVersion != "") | "\(.VulnerabilityID) in \(.PkgName): upgrade to \(.FixedVersion)"' "$json_report" 2>/dev/null | head -20 || echo "  None found or unable to parse"
    fi
}

# Main execution
main() {
    echo -e "Target Image: ${IMAGE_NAME}"
    echo -e "Timestamp:    ${TIMESTAMP}"
    echo ""
    
    check_trivy
    setup_reports
    scan_image "$IMAGE_NAME"
    count_cves
    compare_with_baseline "$IMAGE_NAME"
    generate_recommendations
    
    echo ""
    echo -e "${BLUE}==============================================================================${NC}"
    echo -e "${GREEN}Scan complete! Reports saved to: ${REPORT_DIR}/${NC}"
    echo -e "${BLUE}==============================================================================${NC}"
}

# Run main function
main
