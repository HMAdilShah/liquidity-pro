#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
frontend="$root/frontend"
site="$root/site"

if ! command -v flutter >/dev/null 2>&1; then
  export PATH="$HOME/sdks/flutter/bin:$PATH"
fi

python3 "$root/scripts/generate_app_icons.py"

(
  cd "$frontend"
  flutter pub get
  flutter build web --pwa-strategy=none --web-resources-cdn --no-wasm-dry-run
  flutter build apk --release
)

# Keep the server routes and observer implementation already in site/.
# Do not copy the Android APK into site/ — opaque binaries are not publishable.
tar -C "$frontend/build/web" --exclude=canvaskit -cf - . | tar -C "$site" -xf -
rm -f "$site/liquidity-pro.apk"

echo "Built web release into $site (APK stays under frontend/build/app/outputs only)"
