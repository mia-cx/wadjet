#!/bin/bash
# Build build/Wadjet-<version>.dmg for other people's Macs: signed with the
# team's Developer ID Application certificate, which must be in the keychain,
# and notarized by Apple.
#
# Notarizing needs an App Store Connect API key: APP_STORE_CONNECT_KEY_PATH is
# its .p8 file, with APP_STORE_CONNECT_KEY_ID and APP_STORE_CONNECT_ISSUER_ID
# beside it.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${APP_STORE_CONNECT_KEY_PATH:?}" "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The archive is signed ad hoc and only the export signs for real. Never pass
# -allowProvisioningUpdates to the archive: it creates a development
# certificate per run, and Apple caps those.
xcodebuild archive -project Wadjet.xcodeproj -scheme Wadjet -configuration Release \
    -destination "generic/platform=macOS" -archivePath "$work/Wadjet.xcarchive" \
    -derivedDataPath build/DerivedData ARCHS=arm64 CODE_SIGN_IDENTITY=- \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS="\$(inherited) CLEAR_GLASS_PATCH" -quiet
xcodebuild -exportArchive -archivePath "$work/Wadjet.xcarchive" -exportPath "$work/export" \
    -exportOptionsPlist ExportOptions.plist

app="$work/export/Wadjet.app"
ditto -c -k --keepParent "$app" "$work/Wadjet.zip"
xcrun notarytool submit "$work/Wadjet.zip" --wait --timeout 30m \
    --key "$APP_STORE_CONNECT_KEY_PATH" --key-id "$APP_STORE_CONNECT_KEY_ID" \
    --issuer "$APP_STORE_CONNECT_ISSUER_ID"
# fails unless Apple accepted the submission
xcrun stapler staple "$app"
spctl --assess --type execute --verbose=2 "$app"

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg="build/Wadjet-$version.dmg"
mkdir "$work/dmg"
ditto "$app" "$work/dmg/Wadjet.app"
ln -s /Applications "$work/dmg/Applications"
hdiutil create -volname Wadjet -srcfolder "$work/dmg" -ov -format UDZO "$dmg"
shasum -a 256 "$dmg"
