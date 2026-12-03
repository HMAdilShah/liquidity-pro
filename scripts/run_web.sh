#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/frontend"
flutter run -d web-server --web-hostname 0.0.0.0 --web-port "${WEB_PORT:-8742}" --dart-define=API_BASE="${API_BASE:-http://127.0.0.1:8741}"
