# Local OTEL Testing Environment

Test the OTEL Collector configuration locally without sending data to production Splunk.

## Prerequisites

- Docker
- kind (Kubernetes in Docker)
- kubectl
- helm

```bash
# Install prerequisites on macOS
brew install kind kubectl helm
```

## Quick Start

```bash
# 1. Setup everything
chmod +x setup-kind.sh cleanup-kind.sh
./setup-kind.sh

# 2. Watch logs from mock Splunk HEC (see received events)
docker logs -f mock-splunk-hec

# 3. In another terminal, watch OTEL collector
kubectl logs -n otel -l app=splunk-otel-collector -f

# 4. Cleanup when done
./cleanup-kind.sh
```

## What Gets Created

1. **kind cluster** (`otel-test`) - Local Kubernetes cluster
2. **Mock Splunk HEC** - Python HTTP server listening on :8088
3. **OTEL Collector** - Deployed with test configuration
4. **Test pods** - In `dummy-test` namespace generating logs and metrics
   - `log-generator` - Generates structured and unstructured logs
   - `dummy-operator-mock` - Simulates operator logs
   - `metrics-generator` - Exposes Prometheus metrics endpoint

## Architecture

```text
┌───────────────────────────────────────┐
│             Test Pods                 │
│             (dummy-test)              │
│             - log-generator           │
│             - operator-mock           │
│             - metrics-generator       │
└──────────┬────────────────────────────┘
           │ writes logs        │ exposes :8080/metrics
           ▼                    ▼
┌─────────────────────┐  ┌──────────────────┐
│  /var/log/pods/     │  │  Prometheus      │
│  Container logs     │  │  Metrics         │
└──────────┬──────────┘  └────────┬─────────┘
           │ reads from           │ scrapes
           ▼                      ▼
┌─────────────────────────────────────────┐
│  OTEL Collector                         │
│  - filelog receiver (logs)              │
│  - prometheus receiver (metrics)        │
│  - processors & filters                 │
└──────────┬──────────────────────────────┘
           │ HTTP POST
           ▼
┌─────────────────────┐
│  Mock Splunk HEC    │
│  localhost:8088     │
│  - logs to stdout   │
│  - persists to file │
│  - /stats endpoint  │
└─────────────────────┘
```

## Verification Steps

### 1. Check logs are being generated

```bash
kubectl logs -n dummy-test -l app=log-generator --tail=20
```

### 2. Check metrics are being exposed

```bash
# Check metrics endpoint
kubectl exec -n dummy-test deploy/metrics-generator -- wget -qO- http://localhost:8080/metrics

# Or port-forward to access from host
kubectl port-forward -n dummy-test svc/metrics-generator 8080:8080
curl http://localhost:8080/metrics
```

### 3. Check OTEL collector is running

```bash
kubectl get pods -n otel
kubectl logs -n otel -l app=splunk-otel-collector | grep "Everything is ready"
```

### 4. Verify logs are collected

```bash
# Should show events with index u3300_dummy
docker logs mock-splunk-hec | grep "u3300_dummy"
```

### 5. Verify metrics are collected

```bash
# Check OTEL collector logs for Prometheus scraping
kubectl logs -n otel -l app=splunk-otel-collector | grep "dummy-metrics"
```

### 6. Check mock Splunk statistics

```bash
# View statistics endpoint
curl http://localhost:8088/stats

# Or check health
curl http://localhost:8088/services/collector/health
```

### 7. Analyze persisted events

```bash
# Events are persisted to /tmp/mock-splunk-events.jsonl in the container
docker exec mock-splunk-hec cat /tmp/mock-splunk-events.jsonl | jq .

# Count events by index
docker exec mock-splunk-hec cat /tmp/mock-splunk-events.jsonl | jq -r '.event.index' | sort | uniq -c
```

### 8. Check for errors

```bash
kubectl logs -n otel -l app=splunk-otel-collector | grep -i error
```

## Testing Specific Features

### Test log filtering (health checks excluded)

```bash
# Generate health check logs (should be filtered out)
kubectl exec -n dummy-test deploy/log-generator -- sh -c 'echo "GET /healthz HTTP/1.1"'

# Check mock Splunk - should NOT see health check logs
docker logs mock-splunk-hec --tail 50
```

### Test JSON parsing

```bash
# Structured logs should be parsed
kubectl exec -n dummy-test deploy/log-generator -- sh -c 'echo "{\"level\":\"info\",\"custom\":\"field\",\"msg\":\"test\"}"'

# Check if parsed correctly in mock Splunk
docker logs mock-splunk-hec --tail 20
```

### Test Kubernetes metadata enrichment

```bash
# Check that k8s metadata is added
docker logs mock-splunk-hec | grep -A 10 "k8s.namespace.name"
```

### Test metrics collection

```bash
# View raw metrics from test pod
kubectl exec -n dummy-test deploy/metrics-generator -- wget -qO- http://localhost:8080/metrics

# Check OTEL collector is scraping metrics
kubectl logs -n otel -l app=splunk-otel-collector | grep "prometheus/dummy"

# View processed metrics in OTEL collector debug output
kubectl logs -n otel -l app=splunk-otel-collector | grep -A 5 "dummy_requests_total"
```

### Test resource limits

```bash
# Check resource allocation for test pods
kubectl top pods -n dummy-test

# View resource limits
kubectl describe pod -n dummy-test -l app=log-generator | grep -A 5 "Limits:"
```

## Mock Splunk HEC Features

The enhanced mock server includes:

### Event Persistence

All events are persisted to `/tmp/mock-splunk-events.jsonl` for post-test analysis:

```bash
# View all persisted events
docker exec mock-splunk-hec cat /tmp/mock-splunk-events.jsonl | jq .

# Count events by index
docker exec mock-splunk-hec cat /tmp/mock-splunk-events.jsonl | jq -r '.event.index' | sort | uniq -c

# Filter events from specific namespace
docker exec mock-splunk-hec cat /tmp/mock-splunk-events.jsonl | jq 'select(.event.fields."k8s.namespace.name" == "dummy-test")'
```

### Health Check Endpoint

Standard Splunk HEC health check:

```bash
curl http://localhost:8088/services/collector/health
```

### Statistics Endpoint

View mock server statistics:

```bash
curl http://localhost:8088/stats | jq .
```

Output includes:

- Total number of requests received
- Total number of events processed
- Event log file location and status

## Mock Splunk HEC Output Format

The mock server logs each received event with:

- Timestamp
- Request headers (including auth token)
- Full JSON payload
- Extracted summary (index, source, namespace, pod, etc.)

Example output:

```text
================================================================================
[2026-02-03T10:30:45.123456] Received HEC Event
Path: /services/collector/event
Headers:
  Authorization: Splunk test-token-12345

Body:
{
  "time": 1707826245.123,
  "host": "kind-test-cluster",
  "source": "otel",
  "sourcetype": "kube:container:dummy",
  "index": "u3300_dummy",
  "event": {
    "body": "{\"level\":\"info\",\"msg\":\"Processing request 42\"}",
    "k8s.namespace.name": "dummy-test",
    "k8s.pod.name": "log-generator-abc123",
    "k8s.container.name": "log-generator",
    "cluster_name": "kind-test-cluster"
  }
}

📝 Event Summary:
  Index: u3300_dummy
  Source: otel
  Sourcetype: kube:container:dummy
  Namespace: dummy-test
  Pod: log-generator-abc123
  Container: log-generator
```

## Troubleshooting

### OTEL collector not starting

```bash
kubectl describe pod -n otel -l app=splunk-otel-collector
kubectl logs -n otel -l app=splunk-otel-collector
```

### No logs reaching mock Splunk

```bash
# Check if collector can reach mock Splunk
kubectl exec -n otel deploy/splunk-otel-collector-agent -- \
  wget -O- http://mock-splunk-hec:8088

# Check collector logs for errors
kubectl logs -n otel -l app=splunk-otel-collector | grep -i "splunk_hec"
```

### Mock Splunk not receiving on host

```bash
# Check if mock is running
docker ps | grep mock-splunk-hec

# Check logs
docker logs mock-splunk-hec

# Test from host
curl -X POST http://localhost:8088/services/collector/event \
  -H "Authorization: Splunk test-token" \
  -d '{"event":"test"}'
```

## Customization

### Change log volume

Edit [test-pods.yaml](test-pods.yaml) and adjust the sleep duration (lower = more logs)

### Test different namespaces

Create additional namespaces with `dummy*` prefix:

```bash
kubectl create namespace dummy-custom
kubectl run test -n dummy-custom --image=busybox -- sh -c 'while true; do echo "test"; sleep 1; done'
```

### Modify OTEL configuration

Edit [otel-values-local.yaml](otel-values-local.yaml) and reapply:

```bash
helm upgrade splunk-otel-collector \
  splunk-otel-collector-chart/splunk-otel-collector \
  --namespace otel \
  --values otel-values-local.yaml \
  --reuse-values
```

## Files

- `setup-kind.sh` - Automated setup script
- `cleanup-kind.sh` - Cleanup script
- `mock-splunk-hec.py` - Mock HEC endpoint
- `Dockerfile.mock-splunk` - Container for mock HEC
- `otel-values-local.yaml` - OTEL Helm values for local testing
- `test-pods.yaml` - Sample workloads generating logs
- `README.md` - This file
