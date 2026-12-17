#!/bin/bash
# Builds a signed, notarized DMG of WiFi Lanes for GitHub Releases + Homebrew.
#
#   tools/release.sh            full release: Developer ID signing + notarization
#   tools/release.sh --local    no Developer ID / notarization: a DMG that only runs on Macs
#                               signed into your team (checks the build + packaging steps)
#
# One-time setup (see RELEASING.md):
#   1. A "Developer ID Application" certificate in the login keychain.
#   2. xcrun notarytool store-credentials wifilanes-notary --apple-id <id> --team-id 3GYFC32TY6
#
# Output: build/release/WiFiLanes-<version>.dmg and its SHA-256 (for the Homebrew cask).
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="WiFi Lanes"
SCHEME="WiFiLanes"
TEAM_ID="3GYFC32TY6"
NOTARY_PROFILE="${NOTARY_PROFILE:-wifilanes-notary}"
LOCAL=0
[[ "${1:-}" == "--local" ]] && LOCAL=1

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' project.yml | head -1)
[[ -n "$VERSION" ]] || { echo "MARKETING_VERSION not found in project.yml" >&2; exit 1; }
OUT="build/release"
ARCHIVE="$OUT/$SCHEME.xcarchive"
EXPORT="$OUT/export"
DMG="$OUT/$SCHEME-$VERSION.dmg"
APP="$EXPORT/$APP_NAME.app"

step() { printf '\n==> %s\n' "$*"; }

if [[ $LOCAL == 0 ]]; then
    security find-identity -v -p codesigning | grep -q "Developer ID Application" || {
        echo "No 'Developer ID Application' certificate found. See RELEASING.md, or use --local." >&2; exit 1; }
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 || {
        echo "No notarytool credentials named '$NOTARY_PROFILE'. See RELEASING.md." >&2; exit 1; }
fi

step "Clean $OUT"
rm -rf "$OUT" && mkdir -p "$OUT"

step "Tests"
command -v xcodegen >/dev/null && xcodegen generate -q
xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -destination 'platform=macOS' \
    -derivedDataPath build/DD test -quiet

step "Archive $VERSION (Release)"
xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive -quiet

if [[ $LOCAL == 1 ]]; then
    step "Copy app from archive (development-signed, not notarized)"
    mkdir -p "$EXPORT"
    ditto "$ARCHIVE/Products/Applications/$APP_NAME.app" "$APP"
else
    step "Export with Developer ID"
    cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
        -exportOptionsPlist "$OUT/ExportOptions.plist" -quiet

    step "Notarize the app"
    ditto -c -k --keepParent "$APP" "$OUT/app.zip"
    xcrun notarytool submit "$OUT/app.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm "$OUT/app.zip"
fi

step "Verify app signature"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q personal-information.location \
    || { echo "Location entitlement missing from the signed app" >&2; exit 1; }

step "Build DMG"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" -quiet
rm -rf "$STAGE"

if [[ $LOCAL == 0 ]]; then
    step "Sign + notarize the DMG"
    IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:.*(\('"$TEAM_ID"'\))\)".*/\1/p' | head -1)
    codesign --sign "$IDENTITY" --timestamp "$DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"

    step "Gatekeeper check"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
    spctl --assess --type execute --verbose=2 "$APP"
fi

SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
step "Done"
echo "DMG:     $DMG"
echo "Version: $VERSION"
echo "SHA-256: $SHA"
[[ $LOCAL == 1 ]] && echo "(local build: not notarized; other Macs will refuse to open it)"
exit 0
