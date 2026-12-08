#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

unsigned=false
case ${1:-} in
  --unsigned) unsigned=true; shift ;;
  --help|-h)
    echo "Usage: $0 [--unsigned] [output-directory]"
    echo 'Release builds require PULSE_APPLICATION_IDENTITY and PULSE_INSTALLER_IDENTITY.'
    echo 'Notary profile: codex-pulse-notary (override with PULSE_NOTARY_PROFILE).'
    exit 0 ;;
esac
if [[ $# -gt 1 || ${1:-} == -* ]]; then
  echo "Usage: $0 [--unsigned] [output-directory]" >&2
  exit 2
fi

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
build_number=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)
out=${1:-build/release}
filename=Codex-Pulse-macOS-universal.pkg
if $unsigned; then
  export PULSE_APPLICATION_IDENTITY=
  filename=Codex-Pulse-$version-macOS-universal-unsigned.pkg
else
  : "${PULSE_APPLICATION_IDENTITY:?Set PULSE_APPLICATION_IDENTITY to the Developer ID Application signing identity.}"
  : "${PULSE_INSTALLER_IDENTITY:?Set PULSE_INSTALLER_IDENTITY to the Developer ID Installer signing identity.}"
  if [[ ! $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ || ! $build_number =~ ^[1-9][0-9]*$ ]]; then
    echo "Expected a three-part release version and a positive integer build number in Info.plist." >&2
    exit 1
  fi
fi
notary_profile=${PULSE_NOTARY_PROFILE:-codex-pulse-notary}

notarize() {
  local archive=$1 response=$1.notary.plist status request_id
  if ! xcrun notarytool submit "$archive" --keychain-profile "$notary_profile" \
    --wait --output-format plist > "$response"; then
    cat "$response" >&2
    return 1
  fi
  status=$(/usr/libexec/PlistBuddy -c 'Print :status' "$response")
  request_id=$(/usr/libexec/PlistBuddy -c 'Print :id' "$response")
  if [[ $status != Accepted ]]; then
    echo "Notarization returned $status for $(basename "$archive") (request $request_id)." >&2
    xcrun notarytool log "$request_id" --keychain-profile "$notary_profile" >&2
    return 1
  fi
  echo "Notarization accepted for $(basename "$archive") (request $request_id)."
}

mkdir -p "$out"
work=$(mktemp -d "$out/.codex-pulse.XXXXXX")
trap 'rm -r "$work"' EXIT
mkdir -p "$work/scripts"
./build.sh "$work/bundle" --universal
app="$work/bundle/Codex Pulse.app"
for exe in Contents/MacOS/CodexPulse Contents/Helpers/CodexPulseLauncher; do
  lipo "$app/$exe" -verify_arch arm64
  lipo "$app/$exe" -verify_arch x86_64
done
if ! $unsigned; then
  # The installer extracts a script resource. Staple the app itself before embedding it.
  ditto -c -k --keepParent "$app" "$work/Pulse-for-notary.zip"
  notarize "$work/Pulse-for-notary.zip"
  xcrun stapler staple "$app"
fi
ditto -c -k --keepParent "$app" "$work/scripts/Pulse.zip"
if ! $unsigned; then
  ditto -x -k "$work/scripts/Pulse.zip" "$work/repacked"
  xcrun stapler validate "$work/repacked/Codex Pulse.app"
fi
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
package="$work/$filename"
product_args=(--distribution "$work/Distribution" --package-path "$work")
if ! $unsigned; then
  product_args+=(--sign "$PULSE_INSTALLER_IDENTITY" --timestamp)
fi
productbuild "${product_args[@]}" "$package"
if ! $unsigned; then
  notarize "$package"
  xcrun stapler staple "$package"
  xcrun stapler validate "$package"
  pkgutil --check-signature "$package"
  checksum=$(shasum -a 256 "$package")
  printf '{"version":"%s","build":%s,"sha256":"%s"}\n' \
    "$version" "$build_number" "${checksum%% *}" > "$work/Codex-Pulse-update.json"
fi
mv -f "$package" "$out/$filename"
echo "Built $out/$filename"
if ! $unsigned; then
  mv -f "$work/Codex-Pulse-update.json" "$out/Codex-Pulse-update.json"
  echo "Built $out/Codex-Pulse-update.json"
fi
