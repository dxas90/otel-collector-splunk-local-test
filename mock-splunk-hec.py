#!/usr/bin/env python3
"""
Mock Splunk HEC endpoint for local testing
Listens on port 8088 and logs all received events
"""
import json
import gzip
import os
from http.server import HTTPServer, BaseHTTPRequestHandler
from datetime import datetime
import sys
from io import BytesIO
from pathlib import Path

class SplunkHECHandler(BaseHTTPRequestHandler):
    event_log_file = "/tmp/mock-splunk-events.jsonl"
    stats = {"total_events": 0, "total_requests": 0}

    def do_POST(self):
        self.stats["total_requests"] += 1
        content_length = int(self.headers.get('Content-Length', 0))
        body = self.rfile.read(content_length)

        # Handle gzip compression
        content_encoding = self.headers.get('Content-Encoding', '').lower()
        if content_encoding == 'gzip' or body[:2] == b'\x1f\x8b':
            try:
                body = gzip.decompress(body)
            except Exception as e:
                print(f"⚠️  Failed to decompress: {e}")

        # Log the request
        timestamp = datetime.now().isoformat()
        print(f"\n{'='*80}")
        print(f"[{timestamp}] 📥 Received HEC Event")
        print(f"Path: {self.path}")
        print(f"Content-Encoding: {content_encoding or 'none'}")
        print(f"Content-Length: {content_length} bytes")

        # Parse body - could be single event or multiple events (batch)
        body_str = body.decode('utf-8', errors='ignore')
        events = []

        # Try to parse as multiple JSON objects concatenated
        # Splunk HEC batch format can have multiple JSON objects on one line or separated by newlines
        decoder = json.JSONDecoder()
        pos = 0
        while pos < len(body_str):
            # Skip whitespace
            while pos < len(body_str) and body_str[pos].isspace():
                pos += 1
            if pos >= len(body_str):
                break
            try:
                event, end_idx = decoder.raw_decode(body_str[pos:])
                events.append(event)
                pos += end_idx
            except json.JSONDecodeError as e:
                print(f"⚠️  JSON decode error at position {pos}: {e}")
                print(f"   Remaining data: {body_str[pos:pos+200]}")
                break

        print(f"📊 Events in batch: {len(events)}")
        print(f"{'-'*80}")

        # Process each event
        for i, event in enumerate(events, 1):
            self.stats["total_events"] += 1

            # Persist event to file for analysis
            try:
                with open(self.event_log_file, 'a') as f:
                    event_record = {
                        "timestamp": timestamp,
                        "event": event
                    }
                    f.write(json.dumps(event_record) + "\n")
            except Exception as e:
                print(f"⚠️  Failed to persist event: {e}")

            print(f"\n🔹 Event #{i}")

            # Handle event as dict or other types
            if isinstance(event, dict):
                print(f"  Index: {event.get('index', 'N/A')}")
                print(f"  Source: {event.get('source', 'N/A')}")
                print(f"  Sourcetype: {event.get('sourcetype', 'N/A')}")
                print(f"  Host: {event.get('host', 'N/A')}")

                # Extract fields
                fields = event.get('fields', {})
                if fields and isinstance(fields, dict):
                    print(f"  Fields:")
                    if 'k8s.namespace.name' in fields:
                        print(f"    📦 Namespace: {fields['k8s.namespace.name']}")
                    if 'k8s.pod.name' in fields:
                        print(f"    🎯 Pod: {fields['k8s.pod.name']}")
                    if 'k8s.container.name' in fields:
                        print(f"    📦 Container: {fields['k8s.container.name']}")
                    if 'service.name' in fields:
                        print(f"    🏷️  Service: {fields['service.name']}")

                # Show the actual log message
                event_data = event.get('event', '')
                if event_data:
                    log_preview = str(event_data)[:200]
                    if len(str(event_data)) > 200:
                        log_preview += "..."
                    print(f"  📝 Log: {log_preview}")
            else:
                print(f"  ⚠️  Non-dict event: {type(event).__name__}")
                print(f"  📝 Raw: {str(event)[:200]}")

        # Send Splunk-like success response
        self.send_response(200)
        self.send_header('Content-type', 'application/json')
        self.end_headers()
        response = {
            "text": "Success",
            "code": 0,
            "ackId": len(events)  # Mock ack ID
        }
        self.wfile.write(json.dumps(response).encode())

    def do_GET(self):
        # Health check endpoint - mimic Splunk
        if self.path == '/services/collector/health':
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            response = {
                "text": "HEC is healthy",
                "code": 17
            }
            self.wfile.write(json.dumps(response).encode())
        elif self.path == '/stats' or self.path == '/':
            # Statistics endpoint
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            response = {
                "status": "healthy",
                "total_requests": self.stats["total_requests"],
                "total_events": self.stats["total_events"],
                "event_log_file": self.event_log_file,
                "event_log_exists": os.path.exists(self.event_log_file)
            }
            self.wfile.write(json.dumps(response, indent=2).encode())
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, format, *args):
        # Suppress default logging
        pass

if __name__ == '__main__':
    port = 8088
    server = HTTPServer(('0.0.0.0', port), SplunkHECHandler)

    # Ensure event log directory exists
    event_log_path = Path(SplunkHECHandler.event_log_file)
    event_log_path.parent.mkdir(parents=True, exist_ok=True)

    print(f"🚀 Mock Splunk HEC Server v2.1")
    print(f"📡 Listening on port {port}")
    print(f"✨ Features:")
    print(f"   • Handles gzip compression")
    print(f"   • Processes batched events")
    print(f"   • Splunk-compatible responses")
    print(f"   • Pretty event formatting")
    print(f"   • Event persistence to {SplunkHECHandler.event_log_file}")
    print(f"   • Health check at /services/collector/health")
    print(f"   • Statistics at /stats")
    print(f"\n📊 Waiting for events...\n")
    sys.stdout.flush()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n\n👋 Shutting down...")
        sys.exit(0)
