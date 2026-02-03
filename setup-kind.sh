#!/bin/bash
set -e

echo "🚀 Setting up local OTEL testing environment"
echo ""

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration
CLUSTER_NAME="otel-test"
NAMESPACE="otel"

echo -e "${BLUE}Step 1: Creating kind cluster${NC}"
if kind get clusters | grep -q "^${CLUSTER_NAME}$"; then
    echo "Cluster ${CLUSTER_NAME} already exists"
else
    # Simple kind config for macOS compatibility
    # OTEL collector will read logs from /var/log/pods inside the kind node
    kind create cluster --name ${CLUSTER_NAME} --wait 5m
fi

echo ""
echo -e "${BLUE}Step 2: Starting mock Splunk HEC endpoint${NC}"
cd "$(dirname "$0")"

# Build and start mock endpoint
docker build -f Dockerfile.mock-splunk -t mock-splunk-hec .

# Get kind network
KIND_NETWORK=$(docker network ls --format '{{.Name}}' | grep kind | head -1)
if [ -z "$KIND_NETWORK" ]; then
    KIND_NETWORK="kind"
fi

# Run mock splunk in same network as kind
if docker ps | grep -q mock-splunk-hec; then
    echo "Mock Splunk HEC already running"
else
    docker run -d \
        --name mock-splunk-hec \
        --network ${KIND_NETWORK} \
        -p 8088:8088 \
        mock-splunk-hec
fi

echo ""
echo -e "${BLUE}Step 3: Installing OTEL Collector${NC}"
kubectl config use-context kind-${CLUSTER_NAME}

# Add Splunk OTEL Helm repo
helm repo add splunk-otel-collector-chart https://signalfx.github.io/splunk-otel-collector-chart 2>/dev/null || true
helm repo update

# Create namespace
kubectl create namespace ${NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

# Install OTEL collector with local values
helm upgrade --install splunk-otel-collector \
    splunk-otel-collector-chart/splunk-otel-collector \
    --namespace ${NAMESPACE} \
    --values otel-values-local.yaml \
    --set clusterName=${CLUSTER_NAME} \
    --set splunkPlatform.token="test-token-12345" \
    --set splunkObservability.accessToken="test-access-token" \
    --wait

echo ""
echo -e "${BLUE}Step 4: Deploying test pods${NC}"
kubectl apply -f test-pods.yaml

echo ""
echo -e "${GREEN}✅ Setup complete!${NC}"
echo ""
echo -e "${YELLOW}📊 Monitoring commands:${NC}"
echo ""
echo "# Watch mock Splunk HEC logs (shows received events):"
echo "  docker logs -f mock-splunk-hec"
echo ""
echo "# Watch OTEL collector logs:"
echo "  kubectl logs -n ${NAMESPACE} -l app=splunk-otel-collector -f"
echo ""
echo "# Watch test pod logs:"
echo "  kubectl logs -n dummy-test -l app=log-generator -f"
echo ""
echo "# Check OTEL collector status:"
echo "  kubectl get pods -n ${NAMESPACE}"
echo ""
echo "# Port-forward to mock HEC (optional):"
echo "  # Already exposed on localhost:8088"
echo ""
echo -e "${YELLOW}🧹 Cleanup:${NC}"
echo "  ./cleanup-kind.sh"
