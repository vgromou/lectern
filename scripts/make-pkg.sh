#!/bin/bash
# Builds one installer package with a component choice (Markdown / JSON / XML) from the apps that
# scripts/build-release.sh produced.
#
#   scripts/make-pkg.sh                                              # unsigned
#   scripts/make-pkg.sh --sign "Developer ID Installer: Name (TEAMID)"
#
# Output: $LECTERN_RELEASE_DIR/pkg/Lectern-<version>.pkg
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${LECTERN_RELEASE_DIR:-$HOME/Library/Developer/Xcode/DerivedData/Lectern/release}"
SIGN=""
while [ $# -gt 0 ]; do
    case "$1" in
        --sign) SIGN="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}/\1/p' "$ROOT/project.yml" | head -1)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
mkdir -p "$OUT/pkg" "$WORK/packages" "$WORK/resources"

CHOICES=""
OUTLINE=""
for FORMAT in Markdown JSON XML; do
    APP="Lectern $FORMAT"
    SLUG="$(echo "$FORMAT" | tr '[:upper:]' '[:lower:]')"
    SRC="$OUT/apps/$APP.app"
    [ -d "$SRC" ] || { echo "Missing $SRC: run scripts/build-release.sh first" >&2; exit 1; }
    mkdir -p "$WORK/root-$SLUG/Applications"
    ditto "$SRC" "$WORK/root-$SLUG/Applications/$APP.app"
    # Install exactly into /Applications, even if another copy of the app exists elsewhere.
    pkgbuild --analyze --root "$WORK/root-$SLUG" "$WORK/$SLUG.plist" >/dev/null
    plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/$SLUG.plist"
    pkgbuild --quiet --root "$WORK/root-$SLUG" --component-plist "$WORK/$SLUG.plist" --install-location / \
        --identifier "app.lectern.$SLUG.pkg" --version "$VERSION" "$WORK/packages/lectern-$SLUG.pkg"
    CHOICES+="    <choice id=\"$SLUG\" title=\"$APP\" description=\"Reader for $FORMAT files with a Quick Look preview.\" start_selected=\"true\">
        <pkg-ref id=\"app.lectern.$SLUG.pkg\"/>
    </choice>
    <pkg-ref id=\"app.lectern.$SLUG.pkg\" version=\"$VERSION\">lectern-$SLUG.pkg</pkg-ref>
"
    OUTLINE+="        <line choice=\"$SLUG\"/>
"
done

cat > "$WORK/distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Lectern</title>
    <options customize="always" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <domains enable_localSystem="true"/>
    <os-version min="26.0"/>
    <choices-outline>
$OUTLINE    </choices-outline>
$CHOICES</installer-gui-script>
XML

PKG="$OUT/pkg/Lectern-$VERSION.pkg"
SIGN_ARGS=()
if [ -n "$SIGN" ]; then SIGN_ARGS=(--sign "$SIGN" --timestamp); fi
productbuild --quiet --distribution "$WORK/distribution.xml" --package-path "$WORK/packages" \
    ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} "$PKG"
echo "$PKG"
