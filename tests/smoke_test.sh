#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Running non-destructive CTelemetry smoke tests..."
swift build --product machud-probe
.build/debug/machud-probe --verify
