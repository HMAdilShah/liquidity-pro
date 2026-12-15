#!/usr/bin/env bash
# Publish the built site/ folder to https://hmadilshah.github.io/liquidity-pro-webapp/
# Requires the public GitHub repo: HMAdilShah/liquidity-pro-webapp
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
site="$root/site"
target="${GITHUB_PAGES_REPO:-https://github.com/HMAdilShah/liquidity-pro-webapp.git}"
pages_base="${PAGES_BASE_HREF:-/liquidity-pro-webapp/}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [ ! -f "$site/index.html" ] || [ ! -f "$site/lib/observer.js" ]; then
  echo "site/ is incomplete. Run scripts/build_release.sh first." >&2
  exit 1
fi
if [ ! -f "$site/sw.v24.js" ] && [ ! -f "$site/sw.v19.js" ] && [ ! -f "$site/sw.v18.js" ] && [ ! -f "$site/sw.v16.js" ] && [ ! -f "$site/sw.v11.js" ] && [ ! -f "$site/sw.v10.js" ]; then
  echo "site/ is missing the Pages service worker. Run scripts/build_release.sh first." >&2
  exit 1
fi

echo "Preparing Pages artifact with base href $pages_base ..."
mkdir -p "$work/pages"
tar -C "$site" -cf - . | tar -C "$work/pages" -xf -
find "$work/pages" -name '.DS_Store' -delete
cd "$work/pages"
# Grok builds use /; project Pages need the repo base path.
if [ "$pages_base" != "/" ]; then
  PAGES_BASE_HREF="$pages_base" python3 - <<'PY'
import os
from pathlib import Path
base = os.environ["PAGES_BASE_HREF"]
for name in ("index.html", "404.html"):
    path = Path(name)
    if not path.exists():
        continue
    text = path.read_text(encoding="utf-8")
    text = text.replace('<base href="/">', f'<base href="{base}">')
    text = text.replace("<base href='/'>", f"<base href='{base}'>")
    path.write_text(text, encoding="utf-8")
PY
fi
touch .nojekyll
python3 "$root/scripts/build_desk_apps.py" "$work/pages" "$pages_base"
cp -f index.html 404.html

echo "Cloning $target ..."
GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$target" "$work/repo"
cd "$work/repo"
keep_workflow=0
if [ -f .github/workflows/pages.yml ]; then
  mkdir -p "$work/keep/.github/workflows"
  cp .github/workflows/pages.yml "$work/keep/.github/workflows/pages.yml"
  keep_workflow=1
fi
find . -mindepth 1 -maxdepth 1 ! -name '.git' -exec rm -rf {} +
tar -C "$work/pages" -cf - . | tar -xf -
if [ "$keep_workflow" = 1 ]; then
  mkdir -p .github/workflows
  cp "$work/keep/.github/workflows/pages.yml" .github/workflows/pages.yml
fi
# Keep a short public README on the Pages repo.
cat > README.md <<'EOF'
# LiquidityPro (GitHub Pages)

Public desk mirror: https://hmadilshah.github.io/liquidity-pro-webapp/

Prices and alerts run in the service worker against Yahoo Finance. No broker orders are sent.
EOF

git add -A
if git diff --cached --quiet; then
  echo "GitHub Pages already up to date."
  exit 0
fi

git -c user.name="Cursor Agent" -c user.email="cursoragent@cursor.com" commit -m "Place stop-entry orders beyond a reclaimed sweep, with the swept level as the target."
GIT_TERMINAL_PROMPT=0 git push origin HEAD:main
echo "Published. Open https://hmadilshah.github.io/liquidity-pro-webapp/ (Pages can take a minute)."
