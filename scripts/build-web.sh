#!/bin/zsh
# Builds the Markdown renderer into LecternUI/Resources/Web from web/ (pinned versions in web/package-lock.json).
# node_modules lives on the internal disk because the repository drive is exFAT.
set -euo pipefail
ROOT=${0:A:h:h}
WORK=${LECTERN_WEB_BUILD:-$HOME/Library/Caches/LecternWebBuild}
OUT="$ROOT/LecternUI/Resources/Web"

mkdir -p "$WORK"
cp "$ROOT/web/package.json" "$ROOT/web/package-lock.json" "$WORK/"
(cd "$WORK" && npm ci --no-audit --no-fund --silent)
rm -rf "$WORK/src" && cp -R "$ROOT/web/src" "$WORK/src"

rm -rf "${OUT:?}" && mkdir -p "$OUT/katex/fonts"
"$WORK/node_modules/.bin/esbuild" "$WORK/src/main.js" --bundle --minify --format=iife --target=safari18 \
  --legal-comments=none --outfile="$OUT/render.js"
"$WORK/node_modules/.bin/esbuild" "$WORK/src/highlight.js" --bundle --minify --format=iife --target=safari18 \
  --legal-comments=none --outfile="$OUT/highlight.js"
cp "$ROOT/web/src/render.html" "$ROOT/web/src/render.css" "$OUT/"
cp "$WORK/node_modules/mermaid/dist/mermaid.min.js" "$OUT/"
cp "$WORK/node_modules/katex/dist/katex.min.js" "$WORK/node_modules/katex/dist/katex.min.css" "$OUT/katex/"
cp "$WORK/node_modules/katex/dist/fonts/"*.woff2 "$OUT/katex/fonts/"
# Keep the KaTeX stylesheet on woff2 only (the other font formats are not bundled).
/usr/bin/sed -i '' -E 's/,url\(fonts\/[^)]*\.(woff|ttf)\) format\("(woff|truetype)"\)//g' "$OUT/katex/katex.min.css"
[[ -x /usr/bin/dot_clean ]] && /usr/bin/dot_clean -m "$OUT" 2>/dev/null || true
du -sh "$OUT"
