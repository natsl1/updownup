#!/bin/sh
set -eu
test "$#" -ge 1 && test "$#" -le 2 || { echo "Usage: build-app.sh NEW_APP_PATH [DEVELOPER_ID_APPLICATION]" >&2; exit 2; }
app=$1
identity=${2:--}
test ! -e "$app" || { echo "App output already exists." >&2; exit 1; }
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=."
bin=$(swift build -c release --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/DeskTrace.icns Resources/Assets.car "$app/Contents/Resources/"
cp "$bin/updownup" "$bin/desk-sensor" "$bin/deskdiag" "$app/Contents/MacOS/"
cp LICENSE THIRD-PARTY-NOTICES.txt "$app/Contents/Resources/"
for executable in "$app"/Contents/MacOS/*; do
    strip -S "$executable"
done
cp scripts/Info.plist "$app/Contents/Info.plist"
for component in "$app/Contents/MacOS/desk-sensor" "$app/Contents/MacOS/deskdiag" "$app"; do
    if [ "$identity" = "-" ]; then
        codesign --force --sign - "$component"
    else
        codesign --force --options runtime --timestamp --sign "$identity" "$component"
    fi
done
codesign --verify --deep --strict "$app"
