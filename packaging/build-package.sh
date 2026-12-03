#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
out=${1:-build/release}
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir -p "$work/scripts" "$out"
./build.sh "$work/bundle" --universal
app="$work/bundle/Codex Pulse.app"
for exe in Contents/MacOS/CodexPulse Contents/Helpers/CodexPulseLauncher; do
  lipo "$app/$exe" -verify_arch arm64
  lipo "$app/$exe" -verify_arch x86_64
done
ditto -c -k --keepParent --norsrc "$app" "$work/scripts/Pulse.zip"
cp install.sh packaging/postinstall "$work/scripts/"
pkg_id=io.github.ai-freer.codex-pulse.installer
pkgbuild --nopayload --scripts "$work/scripts" --identifier "$pkg_id" \
  --version "$version" "$work/Pulse.pkg"
cat > "$work/Distribution" <<XML
<installer-gui-script minSpecVersion="2">
  <title>Codex Pulse</title>
  <domains enable_currentUserHome="true" enable_localSystem="false" enable_anywhere="false"/>
  <options customize="never" hostArchitectures="arm64,x86_64"/>
  <allowed-os-versions><os-version min="14.0"/></allowed-os-versions>
  <choices-outline><line choice="install"/></choices-outline>
  <choice id="install" visible="false"><pkg-ref id="$pkg_id"/></choice>
  <pkg-ref id="$pkg_id" version="$version">Pulse.pkg</pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$work/Distribution" --package-path "$work" \
  "$out/Codex-Pulse-$version-macOS-universal.pkg"
