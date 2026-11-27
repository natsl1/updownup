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
test -f dist/updownup.pkg || { echo "Run scripts/package.sh first." >&2; exit 1; }
stage=$(mktemp -d dist/notarization.XXXXXX)
trap 'rm -rf "$stage"' EXIT
pkgutil --expand-full dist/updownup.pkg "$stage/unpacked"
app="$stage/unpacked/updownupComponent.pkg/Payload/updownup.app"
for component in "$app/Contents/MacOS/desk-sensor" "$app/Contents/MacOS/deskdiag" "$app"; do
    codesign --force --options runtime --timestamp --sign "$identity" "$component"
done
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$stage/submission.zip"
if ! xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$profile" --wait --no-progress --output-format plist > "$stage/result.plist"; then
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
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
archive="dist/updownup-$version-notarized.zip"
ditto -c -k --keepParent "$app" "$stage/release.zip"
mv "$stage/release.zip" "$archive"
shasum -a 256 "$archive"
