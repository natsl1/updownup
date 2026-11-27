#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$#" -ne 2 ]; then
    echo 'Usage: scripts/notarize.sh "Developer ID Application: Name (TEAMID)" KEYCHAIN_PROFILE' >&2
    exit 2
fi
identity=$1
profile=$2
case "$identity" in
    "Developer ID Application: "*) ;;
    *) echo "Use the full Developer ID Application identity name." >&2; exit 2 ;;
esac
mkdir -p dist
stage=$(mktemp -d dist/notarization.XXXXXX)
trap 'rm -rf "$stage"' EXIT
xcrun notarytool history --keychain-profile "$profile" --output-format json > /dev/null
app="$stage/updownup.app"
scripts/build-app.sh "$app" "$identity"
dmg="$stage/updownup.dmg"
scripts/make-dmg.sh "$app" "$dmg"
codesign --force --timestamp --identifier local.desktrace.app.dmg --sign "$identity" "$dmg"
codesign --verify --strict "$dmg"
if ! xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --no-progress --output-format plist > "$stage/result.plist"; then
    if id=$(plutil -extract id raw "$stage/result.plist" 2>/dev/null); then
        echo "Submission ID: $id" >&2
        xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    fi
    exit 1
fi
status=$(plutil -extract status raw "$stage/result.plist")
if [ "$status" != "Accepted" ]; then
    id=$(plutil -extract id raw "$stage/result.plist")
    echo "Apple returned $status. Submission ID: $id" >&2
    xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    exit 1
fi
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
spctl --assess --type execute --verbose "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
archive="dist/updownup-$version-notarized.dmg"
mv "$dmg" "$archive"
shasum -a 256 "$archive"
