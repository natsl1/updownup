#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=."
bin=$(swift build -c release --show-bin-path)
mkdir -p dist
stage=$(mktemp -d "dist/.desktrace-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/updownup.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/DeskTrace.icns Resources/Assets.car "$app/Contents/Resources/"
cp "$bin/updownup" "$bin/desk-sensor" "$bin/deskdiag" "$app/Contents/MacOS/"
cp LICENSE THIRD-PARTY-NOTICES.txt "$app/Contents/Resources/"
for executable in "$app"/Contents/MacOS/*; do
    strip -S "$executable"
done
cp scripts/Info.plist "$app/Contents/Info.plist"
for tool in desk-sensor deskdiag; do
    codesign --force --sign - "$app/Contents/MacOS/$tool"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
scripts/installer.sh "$app" dist/updownup.pkg
echo "Install or update with dist/updownup.pkg"
