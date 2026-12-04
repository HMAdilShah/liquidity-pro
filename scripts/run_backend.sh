#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/backend"
if [[ ! -d .venv ]]; then
  python3 -m venv .venv
  .venv/bin/pip install -r requirements.txt
fi
mkdir -p data
export LIQUIDITYPRO_LOCAL_AUTH=allow
exec .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port "${API_PORT:-8741}"
