#!/bin/sh
# Build a per-user installer from a signed updownup bundle.
set -eu
test "$#" -eq 2 || { echo "Usage: installer.sh updownup.app output.pkg" >&2; exit 2; }
app=$1
output=$2
info="$app/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$info")" = local.desktrace.app
codesign --verify --deep --strict "$app"
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$info")
stage=$(mktemp -d "$(dirname "$output")/.desktrace-installer.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/root" "$stage/packages"
ditto "$app" "$stage/root/updownup.app"
pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/components.plist"
/usr/libexec/PlistBuddy -c 'Set :0:BundleOverwriteAction upgrade' "$stage/components.plist"
pkgbuild --root "$stage/root" --install-location Applications --ownership preserve \
    --component-plist "$stage/components.plist" --identifier local.desktrace.installer \
    --version "$build" "$stage/packages/updownupComponent.pkg"
cat > "$stage/distribution.xml" <<'XML'
<installer-gui-script minSpecVersion="2">
  <title>updownup</title>
  <options customize="never" hostArchitectures="arm64"/>
  <domains enable_anywhere="false" enable_currentUserHome="true" enable_localSystem="false"/>
  <choices-outline><line choice="app"/></choices-outline>
  <choice id="app" visible="false"><pkg-ref id="local.desktrace.installer"/></choice>
  <pkg-ref id="local.desktrace.installer">updownupComponent.pkg</pkg-ref>
  <pkg-ref id="local.desktrace.installer"><must-close><app id="local.desktrace.app"/></must-close></pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$stage/distribution.xml" --package-path "$stage/packages" "$stage/product.pkg"
mv -f "$stage/product.pkg" "$output"
