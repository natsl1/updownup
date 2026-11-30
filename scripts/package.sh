#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
format=${1:-dmg}
case "$format" in dmg|pkg) ;; *) echo "Usage: package.sh [dmg|pkg]" >&2; exit 2 ;; esac
mkdir -p dist
stage=$(mktemp -d dist/.updownup-build.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/updownup.app"
scripts/build-app.sh "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
asset="updownup-$version.$format"
if [ "$format" = dmg ]; then
    scripts/make-dmg.sh "$app" "$stage/$asset"
else
    scripts/installer.sh "$app" "$stage/$asset"
fi
mv "$stage/$asset" "dist/$asset"
echo "Created dist/$asset"
