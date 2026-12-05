#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
frontend="$root/frontend"
site="$root/site"

if ! command -v flutter >/dev/null 2>&1; then
  export PATH="$HOME/sdks/flutter/bin:$PATH"
fi

python3 "$root/scripts/generate_app_icons.py"

# Service worker imports the observer module; keep Flutter web and site API in sync.
mkdir -p "$frontend/web/lib"
cp "$site/lib/observer.js" "$frontend/web/lib/observer.js"

(
  cd "$frontend"
  flutter pub get
  flutter build web --pwa-strategy=none --web-resources-cdn --no-wasm-dry-run --base-href /
  # APK is optional for workstation builds; skip when ANDROID_HOME is unset.
  if command -v flutter >/dev/null && [ -n "${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}" ]; then
    flutter build apk --release || true
  fi
)

# Keep the server routes and observer implementation already in site/.
# Do not copy the Android APK into site/ — opaque binaries are not publishable.
tar -C "$frontend/build/web" --exclude=canvaskit -cf - . | tar -C "$site" -xf -
# Restore API routes if the web copy ever shadowed them (lib/observer comes from web build).
cp "$frontend/web/lib/observer.js" "$site/lib/observer.js"
cp "$site/index.html" "$site/404.html"
rm -f "$site/liquidity-pro.apk"

echo "Built web release into $site (APK stays under frontend/build/app/outputs only)"
