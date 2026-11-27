#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
plist=$(mktemp)
trap 'rm -f "$plist"' EXIT
xcrun actool --compile Resources --platform macosx --minimum-deployment-target 14.0 \
    --app-icon DeskTrace --output-partial-info-plist "$plist" scripts/icon/DeskTrace.icon
