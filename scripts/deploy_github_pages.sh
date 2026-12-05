#!/usr/bin/env bash
# Publish the built site/ folder to https://hmadilshah.github.io/
# Requires a public GitHub repo: HMAdilShah/HMAdilShah.github.io (user Pages).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
site="$root/site"
target="${GITHUB_PAGES_REPO:-https://github.com/HMAdilShah/HMAdilShah.github.io.git}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [ ! -f "$site/index.html" ] || [ ! -f "$site/sw.js" ] || [ ! -f "$site/lib/observer.js" ]; then
  echo "site/ is incomplete. Run scripts/build_release.sh first." >&2
  exit 1
fi

echo "Cloning $target ..."
GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$target" "$work/pages"
cd "$work/pages"

# Replace published files with the workstation build (keep .git).
find . -mindepth 1 -maxdepth 1 ! -name '.git' -exec rm -rf {} +
tar -C "$site" -cf - . | tar -xf -
touch .nojekyll
cp -f index.html 404.html

git add -A
if git diff --cached --quiet; then
  echo "GitHub Pages already up to date."
  exit 0
fi

git -c user.name="Cursor Agent" -c user.email="cursoragent@cursor.com" commit -m "Publish LiquidityPro to GitHub Pages"
GIT_TERMINAL_PROMPT=0 git push origin HEAD:main
echo "Published. Open https://hmadilshah.github.io/ (Pages can take a minute to refresh)."
