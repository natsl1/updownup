#!/bin/sh
set -eu
test "$#" -eq 2 || { echo "Usage: make-dmg.sh APP_PATH NEW_DMG_PATH" >&2; exit 2; }
app=$1
output=$2
root=$(cd "$(dirname "$0")/.." && pwd)
builder="$root/.build/dmg-tools/bin/dmgbuild"
if [ ! -x "$builder" ]; then
    builder=$(command -v dmgbuild) || { echo "Install the DMG build tool as described in docs/guide.md under Build and test." >&2; exit 1; }
fi
test ! -e "$output" || { echo "DMG output already exists." >&2; exit 1; }
codesign --verify --deep --strict "$app"
"$builder" -s "$root/scripts/dmg/layout.py" -D "app=$app" -D "background=$root/scripts/dmg/desert.png" updownup "$output"
hdiutil verify "$output"
