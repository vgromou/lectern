#!/bin/bash
# Merges the strings the compiler extracted during the last build into the shared String Catalog.
# Run after: xcodebuild -scheme LecternAll ... build
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${DERIVED:-$HOME/Library/Developer/Xcode/DerivedData/Lectern}"
BUILD="$DERIVED/Build/Intermediates.noindex/Lectern.build/Debug"
args=()
while IFS= read -r -d '' f; do
    args+=(--stringsdata "$f")
done < <(find "$BUILD" -name '*.stringsdata' ! -path '*LecternUITests*' -print0)
xcrun xcstringstool sync "$ROOT/LecternUI/Resources/Localizable.xcstrings" "${args[@]}"
echo "Synced $(( ${#args[@]} / 2 )) stringsdata files."
PY="$(command -v python3)"
[ -x /opt/homebrew/bin/python3 ] && PY=/opt/homebrew/bin/python3
"$PY" "$ROOT/scripts/plurals.py" "$ROOT/LecternUI/Resources/Localizable.xcstrings"
