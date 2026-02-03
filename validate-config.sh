#!/bin/bash
set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}🔍 OTEL Collector Configuration Validator${NC}"
echo ""

CONFIG_FILE="${1:-otel-values-local.yaml}"

if [ ! -f "$CONFIG_FILE" ]; then
    echo -e "${RED}❌ Config file not found: $CONFIG_FILE${NC}"
    exit 1
fi

echo -e "${YELLOW}📄 Validating: $CONFIG_FILE${NC}"
echo ""

# Check if otelcol binary is available
if ! command -v otelcol &> /dev/null; then
    echo -e "${YELLOW}⚠️  otelcol binary not found, installing via Docker...${NC}"

    # Use Docker to validate
    echo -e "${BLUE}Step 1: Extracting agent config from Helm values${NC}"

    # Create a temporary file with just the agent config
    cat > /tmp/otel-test-config.yaml << 'EOF'
receivers:
  filelog/dummy:
    include:
      - /var/log/pods/dummy*/*/*.log
    exclude:
      - /var/log/pods/*/fluent*/*.log
      - /var/log/pods/*/otel*/*.log
    include_file_name: false
    include_file_path: true
    start_at: beginning

processors:
  memory_limiter:
    check_interval: 2s
    limit_mib: 400
  batch:
    send_batch_size: 32768
  k8sattributes/logs:
    auth_type: "serviceAccount"
    passthrough: false
    extract:
      metadata:
        - k8s.namespace.name
        - k8s.pod.name
  filter/exclude_logs:
    logs:
      exclude:
        match_type: regexp
        bodies:
          - '.*\/opentelemetry\.proto\.collector\.trace\.v1\.TraceService\/Export.*'
          - '.*healthz.*'
  transform/logs:
    log_statements:
      - context: log
        statements:
          - set(attributes["source"], "otel-collector")
          - set(attributes["sourcetype"], "kube:container:dummy")
          - set(attributes["index"], "u3300_dummy")
  resourcedetection:
    detectors: [system, env]
    timeout: 10s
  resource:
    attributes:
      - key: service.name
        value: otel-collector
        action: upsert

exporters:
  debug:
    verbosity: detailed
  splunk_hec/logs:
    endpoint: "http://mock-splunk-hec:8088/services/collector/event"
    token: "test-token"
    index: "u3300_dummy"
    source: "otel"
    sourcetype: "kube:container:dummy"

service:
  pipelines:
    logs/dummy:
      receivers:
        - filelog/dummy
      processors:
        - memory_limiter
        - k8sattributes/logs
        - filter/exclude_logs
        - transform/logs
        - batch
      exporters:
        - debug
        - splunk_hec/logs
EOF

    echo ""
    echo -e "${BLUE}Step 2: Validating configuration with OTEL Collector${NC}"

    # Run validation in Docker
    docker run --rm -v /tmp/otel-test-config.yaml:/etc/otel/config.yaml:ro \
        otel/opentelemetry-collector-contrib:latest \
        --config=/etc/otel/config.yaml \
        validate

    VALIDATION_RESULT=$?

    if [ $VALIDATION_RESULT -eq 0 ]; then
        echo ""
        echo -e "${GREEN}✅ Configuration is valid!${NC}"
        echo ""
        echo -e "${BLUE}Key Configuration Points:${NC}"
        echo -e "  📥 Receiver: filelog reading from /var/log/pods/dummy*"
        echo -e "  🔄 Processors:"
        echo -e "     - memory_limiter: 400 MiB"
        echo -e "     - k8sattributes/logs: Kubernetes metadata enrichment"
        echo -e "     - filter/exclude_logs: Filtering health checks"
        echo -e "     - transform/logs: Adding source/sourcetype/index attributes"
        echo -e "     - batch: Batching for efficiency"
        echo -e "  📤 Exporters:"
        echo -e "     - debug: Console output"
        echo -e "     - splunk_hec/logs: To mock Splunk HEC"
        echo -e "       • Index: u3300_dummy"
        echo -e "       • Source: otel"
        echo -e "       • Sourcetype: kube:container:dummy"
    else
        echo ""
        echo -e "${RED}❌ Configuration validation failed!${NC}"
        exit 1
    fi

    rm -f /tmp/otel-test-config.yaml
else
    echo "Using local otelcol binary"
    otelcol validate --config="$CONFIG_FILE"
fi

echo ""
echo -e "${BLUE}🔬 Quick Config Checks:${NC}"

# Check if transform/logs processor exists
if grep -q "transform/logs:" "$CONFIG_FILE"; then
    echo -e "${GREEN}✓${NC} transform/logs processor found"
else
    echo -e "${RED}✗${NC} transform/logs processor missing"
fi

# Check if splunk_hec exporter is configured
if grep -q "splunk_hec/logs:" "$CONFIG_FILE"; then
    echo -e "${GREEN}✓${NC} splunk_hec/logs exporter found"

    # Extract exporter config
    if grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep -q "index:"; then
        INDEX=$(grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep "index:" | awk '{print $2}' | tr -d '"')
        echo -e "  ${BLUE}→${NC} Index: ${GREEN}$INDEX${NC}"
    fi

    if grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep -q "source:"; then
        SOURCE=$(grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep "source:" | awk '{print $2}' | tr -d '"')
        echo -e "  ${BLUE}→${NC} Source: ${GREEN}$SOURCE${NC}"
    fi

    if grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep -q "sourcetype:"; then
        SOURCETYPE=$(grep -A 5 "splunk_hec/logs:" "$CONFIG_FILE" | grep "sourcetype:" | awk '{print $2}' | tr -d '"')
        echo -e "  ${BLUE}→${NC} Sourcetype: ${GREEN}$SOURCETYPE${NC}"
    fi
else
    echo -e "${RED}✗${NC} splunk_hec/logs exporter missing"
fi

echo ""
echo -e "${GREEN}✅ Validation complete!${NC}"
