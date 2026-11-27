#!/bin/sh
set -eu
test "$#" -eq 2 || { echo "Usage: make-dmg.sh APP_PATH NEW_DMG_PATH" >&2; exit 2; }
app=$1
output=$2
codesign --verify --deep --strict "$app"
stage=$(mktemp -d "$(dirname "$output")/.updownup-volume.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto --norsrc "$app" "$stage/updownup.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname updownup -srcfolder "$stage" -fs HFS+ -format UDZO "$output"
hdiutil verify "$output"
