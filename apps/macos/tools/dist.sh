#!/bin/bash
# Build Wadjet for other people's Macs.
#
#   dist.sh dmg <build-number>         notarized build/Wadjet-<version>.dmg
#   dist.sh testflight <build-number>  upload to App Store Connect, for TestFlight
#
# The build number must rise with every TestFlight upload of the same version.
# APP_STORE_CONNECT_KEY_PATH is the App Store Connect API key's .p8 file, with
# APP_STORE_CONNECT_KEY_ID and APP_STORE_CONNECT_ISSUER_ID beside it.
# testflight signs with the certificate Apple keeps, which needs an Admin key.
# dmg needs the team's Developer ID Application certificate in the keychain,
# because Apple's cloud signing refuses API keys for that one.
set -euo pipefail
cd "$(dirname "$0")/.."

usage="usage: dist.sh dmg|testflight <build-number>"
channel="${1:?$usage}"
build="${2:?$usage}"
: "${APP_STORE_CONNECT_KEY_PATH:?}" "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}"

export_signing=()
case "$channel" in
    dmg) conditions="\$(inherited) CLEAR_GLASS_PATCH" ;;
    testflight)
        conditions="\$(inherited)" # the App Store refuses the private glass API
        export_signing=(
            -allowProvisioningUpdates
            -authenticationKeyPath "$APP_STORE_CONNECT_KEY_PATH"
            -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID"
            -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"
        ) ;;
    *) echo "$usage" >&2; exit 64 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The archive is signed ad hoc and only the export signs for real. Never pass
# -allowProvisioningUpdates to the archive: it creates a development
# certificate per run, and Apple caps those.
xcodebuild archive -project Wadjet.xcodeproj -scheme Wadjet -configuration Release \
    -destination "generic/platform=macOS" -archivePath "$work/Wadjet.xcarchive" \
    -derivedDataPath build/DerivedData ARCHS=arm64 CODE_SIGN_IDENTITY=- \
    CURRENT_PROJECT_VERSION="$build" SWIFT_ACTIVE_COMPILATION_CONDITIONS="$conditions" -quiet

# for testflight, the export is also the upload
xcodebuild -exportArchive -archivePath "$work/Wadjet.xcarchive" -exportPath "$work/export" \
    -exportOptionsPlist "ExportOptions-$channel.plist" ${export_signing[@]+"${export_signing[@]}"}

[[ "$channel" == testflight ]] && exit 0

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
