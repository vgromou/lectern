#!/bin/bash
# Builds Release versions of the three Lectern apps, one .dmg per app, and Homebrew casks with checksums.
#
#   scripts/build-release.sh                       # ad-hoc signed, for local testing
#   scripts/build-release.sh --sign "Developer ID Application: Name (TEAMID)" --team TEAMID
#
# Output goes to $LECTERN_RELEASE_DIR (default ~/Library/Developer/Xcode/DerivedData/Lectern/release):
#   apps/<App>.app, dmg/Lectern-<Format>-<version>.dmg, casks/lectern-<format>.rb
# Notarisation is a separate step, see docs/RELEASE.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${LECTERN_RELEASE_DIR:-$HOME/Library/Developer/Xcode/DerivedData/Lectern/release}"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Lectern"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SIGN=""
TEAM=""
while [ $# -gt 0 ]; do
    case "$1" in
        --sign) SIGN="$2"; shift 2 ;;
        --team) TEAM="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done
if [ -n "$SIGN" ] && [ -z "$TEAM" ]; then echo "--sign needs --team" >&2; exit 2; fi

VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}/\1/p' "$ROOT/project.yml" | head -1)"
echo "Lectern $VERSION → $OUT"

# The source drive may be exFAT: AppleDouble files break code signing.
dot_clean -m "$ROOT" 2>/dev/null || true
(cd "$ROOT" && xcodegen generate -q)

mkdir -p "$OUT"
rm -rf "${OUT:?}/apps" "${OUT:?}/dmg" "${OUT:?}/casks" "${OUT:?}/archives" "${OUT:?}/export"
mkdir -p "$OUT/apps" "$OUT/dmg" "$OUT/casks" "$OUT/archives"

SIGN_SETTINGS=()
if [ -n "$SIGN" ]; then
    SIGN_SETTINGS=(CODE_SIGN_IDENTITY="$SIGN" DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Manual
                   ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp)
fi

for FORMAT in Markdown JSON XML; do
    APP="Lectern $FORMAT"
    ARCHIVE="$OUT/archives/Lectern-$FORMAT.xcarchive"
    echo "== $APP"
    xcodebuild archive -project "$ROOT/Lectern.xcodeproj" -scheme "$APP" -configuration Release \
        -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" -derivedDataPath "$DERIVED" \
        ${SIGN_SETTINGS[@]+"${SIGN_SETTINGS[@]}"} -quiet

    if [ -n "$SIGN" ]; then
        PLIST="$OUT/archives/export-options.plist"
        cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>signingStyle</key><string>manual</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLISTEOF
        xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$PLIST" -exportPath "$OUT/export/$FORMAT" -quiet
        ditto "$OUT/export/$FORMAT/$APP.app" "$OUT/apps/$APP.app"
    else
        ditto "$ARCHIVE/Products/Applications/$APP.app" "$OUT/apps/$APP.app"
    fi
    codesign --verify --deep --strict "$OUT/apps/$APP.app"

    # Disk image: the app and a link to /Applications.
    STAGE="$(mktemp -d)"
    ditto "$OUT/apps/$APP.app" "$STAGE/$APP.app"
    ln -s /Applications "$STAGE/Applications"
    DMG="$OUT/dmg/Lectern-$FORMAT-$VERSION.dmg"
    hdiutil create -quiet -volname "$APP" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
    rm -rf "${STAGE:?}"
    if [ -n "$SIGN" ]; then codesign --sign "$SIGN" --timestamp "$DMG"; fi

    # Cask with this version and checksum.
    SLUG="$(echo "$FORMAT" | tr '[:upper:]' '[:lower:]')"
    SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
    sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$SHA/g" "$ROOT/packaging/homebrew/lectern-$SLUG.rb" > "$OUT/casks/lectern-$SLUG.rb"
    echo "   $DMG"
    echo "   sha256 $SHA"

    # Archiving registers its intermediate copies with Launch Services. Once they are deleted, Quick Look still
    # picks their extensions and shows "Extension app.lectern.….quicklook not found". Forget every copy made here,
    # so the installed app (or the Debug build) is the one macOS uses.
    for COPY in "$DERIVED/Build/Intermediates.noindex/ArchiveIntermediates/$APP/InstallationBuildProductsLocation/Applications/$APP.app" \
                "$ARCHIVE/Products/Applications/$APP.app" "$OUT/export/$FORMAT/$APP.app" "$OUT/apps/$APP.app"; do
        "$LSREGISTER" -u "$COPY" 2>/dev/null || true
    done
done

echo "Done. Apps: $OUT/apps, disk images: $OUT/dmg, casks: $OUT/casks"
