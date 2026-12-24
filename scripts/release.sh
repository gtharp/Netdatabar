#!/bin/bash
# Builds, signs, notarizes and packages Netdatabar as dist/Netdatabar-<version>.dmg.
#
# Needs: XcodeGen, a "Developer ID Application" certificate in the keychain, and
# notary credentials saved with `xcrun notarytool store-credentials NetBar`.
# Set NOTARY_PROFILE to use a different profile name.
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${NOTARY_PROFILE:-NetBar}"
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
if [[ -z "$IDENTITY" ]]; then
  echo "error: no Developer ID Application certificate in the keychain" >&2
  exit 1
fi
TEAM=$(sed -E 's/.*\(([A-Z0-9]+)\)$/\1/' <<<"$IDENTITY")

# Work outside the project: folders synced by iCloud (such as Documents) add file
# metadata that codesign rejects.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

xcodegen generate
xcodebuild -project Netdatabar.xcodeproj -scheme Netdatabar -configuration Release \
  -derivedDataPath "$STAGE/build" CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  OTHER_CODE_SIGN_FLAGS=--timestamp build

APP="$STAGE/build/Build/Products/Release/Netdatabar.app"
codesign --verify --strict --verbose=2 "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="$STAGE/Netdatabar-$VERSION.dmg"

# Notarize and staple the app first, so it also opens offline once copied out of the DMG.
ditto -c -k --keepParent "$APP" "$STAGE/app.zip"
xcrun notarytool submit "$STAGE/app.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"

mkdir "$STAGE/dmg"
ditto "$APP" "$STAGE/dmg/Netdatabar.app"
ln -s /Applications "$STAGE/dmg/Applications"
hdiutil create -volname Netdatabar -srcfolder "$STAGE/dmg" -format UDZO -ov "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

spctl --assess --type execute --verbose=2 "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
mkdir -p dist
cp "$DMG" dist/
echo "Ready: dist/$(basename "$DMG")"
