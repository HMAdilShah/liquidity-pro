#!/usr/bin/env bash
# One local workstation: build the web UI, then serve the UI and API together.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ ! -f .env ]]; then
  cp .env.example .env
fi

if [[ ! -d backend/.venv ]]; then
  python3 -m venv backend/.venv
fi
backend/.venv/bin/pip install -r backend/requirements.txt

if command -v flutter >/dev/null 2>&1; then
  (cd frontend && flutter pub get && flutter build web --pwa-strategy=none)
elif [[ ! -f frontend/build/web/index.html ]]; then
  echo "Flutter is not on PATH, and frontend/build/web is missing." >&2
  exit 1
fi

mkdir -p backend/data
cd backend
export LIQUIDITYPRO_LOCAL_AUTH=allow
exec .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port "${API_PORT:-8741}"
