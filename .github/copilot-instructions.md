# OTEL Collector Local Testing Environment

## Purpose
This is a **local testing harness** for validating OpenTelemetry Collector configurations before deploying to production. It simulates the production OTEL→Splunk pipeline using kind (Kubernetes in Docker) and a mock Splunk HEC endpoint.

## Architecture Overview

```
Test Pods → /var/log/pods → OTEL Collector → Mock Splunk HEC
  (dummy-test namespace)     (filelog/prometheus)   (Python HTTP server)
```

**Key Components:**
- **kind cluster** (`otel-test`): Local K8s cluster
- **Mock Splunk HEC** (`mock-splunk-hec.py`): Python server on port 8088 that logs received events and persists to `/tmp/mock-splunk-events.jsonl`
- **OTEL Collector**: Deployed via Helm with test config from `otel-values-local.yaml`
- **Test Workloads** (`test-pods.yaml`): Generates logs and Prometheus metrics in `dummy-test` namespace

## Critical Workflows

### Setup and Testing
```bash
./setup-kind.sh          # Creates cluster, deploys everything
docker logs -f mock-splunk-hec  # Watch received events
kubectl logs -n otel -l app=splunk-otel-collector -f  # Watch collector
./cleanup-kind.sh        # Tear down everything
```

### Configuration Validation
```bash
./validate-config.sh     # Validates OTEL config using Docker (no deployment needed)
```

**Important:** Always validate configs before applying. The script uses `otel/opentelemetry-collector-contrib` Docker image to check syntax.

## Configuration Patterns

### OTEL Config Structure (`otel-values-local.yaml`)
The config follows the production pattern closely, with these key sections:

1. **Receivers**: `filelog/dummy` reads from `/var/log/pods/dummy*/*/*.log`
2. **Processors Pipeline**:
   - `k8sattributes/logs`: Enriches with k8s metadata (namespace, pod, container)
   - `filter/exclude_logs`: Filters out health checks using regex
   - `transform/logs`: Sets `attributes["source"]`, `attributes["sourcetype"]`, `attributes["index"]`
   - `batch`: Batches events for efficiency
3. **Exporters**:
   - `splunk_hec/logs`: Sends to mock HEC with index/source/sourcetype from exporter config
   - `debug`: Logs to collector stdout

**Critical:** The `transform/logs` processor sets attributes, while the `splunk_hec/logs` exporter configuration controls the actual HEC fields sent to Splunk.

### Test Pod Patterns (`test-pods.yaml`)
- **Resource limits**: All pods have requests/limits to simulate production constraints
- **BusyBox compatibility**: Uses BusyBox-specific commands (nc without `-q`, awk for random numbers)
- **Heredoc indentation**: Prometheus metrics in heredocs MUST be indented to avoid YAML parsing issues with colons

Example of proper heredoc:
```yaml
cat > /tmp/metrics.txt <<'METRICS'
# HELP dummy_requests_total
dummy_requests_total{service="dummy-test"} 5432
METRICS
```

## Mock Splunk HEC Specifics

### Event Format
The mock server (`mock-splunk-hec.py`) expects Splunk HEC batch format:
- Handles gzip compression automatically
- Parses concatenated JSON objects (multiple events per request)
- Persists each event with timestamp to `/tmp/mock-splunk-events.jsonl`

### Endpoints
- `POST /services/collector/event`: HEC event endpoint
- `GET /services/collector/health`: Health check
- `GET /stats`: Statistics (total requests/events, log file status)

### Debugging Event Parsing
If you see "JSON decode error", check:
1. The event format is valid JSON
2. Position tracking in the parser (line ~45 of mock-splunk-hec.py)
3. Event might be a non-dict type (handle with `isinstance(event, dict)` check)

## Common Issues

### YAML Parsing Errors in test-pods.yaml
**Symptom:** `error converting YAML to JSON: yaml: line X: could not find expected ':'`

**Cause:** YAML interprets unindented content with colons as keys. This happens with:
- Prometheus metrics format: `metric_name{label="value"} 123`
- Shell heredocs that aren't properly indented

**Fix:** Indent heredoc content to match the shell script context level

### Metrics Pod OOMKilled
**Cause:** Using heavy images like `prom/prometheus` instead of `busybox`

**Fix:** Use BusyBox with static metrics or simple HTTP servers. Keep resource limits: 32Mi-64Mi memory, 50m-100m CPU.

### Mock Splunk Not Receiving Events
**Debugging steps:**
1. Check collector can reach mock: `kubectl exec -n otel deploy/splunk-otel-collector-agent -- wget -O- http://mock-splunk-hec:8088/stats`
2. Check collector logs for errors: `kubectl logs -n otel -l app=splunk-otel-collector | grep -i error`
3. Verify mock is in same Docker network: `docker network ls | grep kind`

## File Reference

- `setup-kind.sh`: Automated setup (cluster, mock HEC, OTEL, test pods)
- `otel-values-local.yaml`: Helm values for OTEL collector (mirrors production structure)
- `test-pods.yaml`: Test workloads with resource limits
- `mock-splunk-hec.py`: Mock HEC endpoint with event persistence
- `validate-config.sh`: Config validation without deployment
- `README.md`: Complete user documentation
