#!/bin/bash

CLUSTER_NAME="otel-test"

echo "🧹 Cleaning up local test environment..."

# Stop and remove mock Splunk
if docker ps -a | grep -q mock-splunk-hec; then
    echo "Stopping mock Splunk HEC..."
    docker stop mock-splunk-hec
    docker rm mock-splunk-hec
fi

# Delete kind cluster
if kind get clusters | grep -q "^${CLUSTER_NAME}$"; then
    echo "Deleting kind cluster..."
    kind delete cluster --name ${CLUSTER_NAME}
fi

echo "✅ Cleanup complete!"
