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
if [ "$format" = dmg ]; then
    scripts/make-dmg.sh "$app" "$stage/updownup.dmg"
    mv "$stage/updownup.dmg" dist/updownup.dmg
else
    scripts/installer.sh "$app" dist/updownup.pkg
fi
echo "Created dist/updownup.$format"
