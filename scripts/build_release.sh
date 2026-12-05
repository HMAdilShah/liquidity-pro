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
  flutter build web --pwa-strategy=none --web-resources-cdn --no-wasm-dry-run --base-href "${BASE_HREF:-/}"
  # APK is optional for workstation builds; skip when ANDROID_HOME is unset.
  if command -v flutter >/dev/null && [ -n "${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}" ]; then
    flutter build apk --release || true
  fi
)

# Keep the server routes and observer implementation already in site/.
# Do not copy the Android APK into site/ — opaque binaries are not publishable.
observer_backup="$(mktemp)"
cp "$site/lib/observer.js" "$observer_backup"
api_backup="$(mktemp -d)"
cp -a "$site/api" "$api_backup/api"
tar -C "$frontend/build/web" --exclude=canvaskit -cf - . | tar -C "$site" -xf -
mkdir -p "$site/lib"
cp "$observer_backup" "$site/lib/observer.js"
rm -rf "$site/api"
cp -a "$api_backup/api" "$site/api"
cp "$site/index.html" "$site/404.html"
touch "$site/.nojekyll"
rm -f "$observer_backup" "$site/liquidity-pro.apk"
rm -rf "$api_backup"

echo "Built web release into $site (APK stays under frontend/build/app/outputs only)"
