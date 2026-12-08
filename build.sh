#!/bin/bash
set -eu
cd "$(dirname "$0")"
output=${1:-build}
staging=$(mktemp -d)
trap '/bin/rm -r "$staging"' EXIT
bundle="$staging/Codex Pulse.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Helpers" "$bundle/Contents/Resources"
cp Info.plist "$bundle/Contents/Info.plist"
cp AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
export MACOSX_DEPLOYMENT_TARGET=14.0
compile() {
  local executable=$1
  shift
  if [[ $universal == 1 ]]; then
    for arch in arm64 x86_64; do
      swiftc -O -swift-version 5 -target "$arch-apple-macos$MACOSX_DEPLOYMENT_TARGET" "$@" -o "$staging/$arch"
    done
    lipo -create "$staging/arm64" "$staging/x86_64" -output "$executable"
  else
    swiftc -O -swift-version 5 "$@" -o "$executable"
  fi
}
universal=0
if [[ ${2:-} == --universal ]]; then universal=1; fi
compile "$bundle/Contents/MacOS/CodexPulse" *.swift
compile "$bundle/Contents/Helpers/CodexPulseLauncher" Launcher/main.swift UpdatePackage.swift
signing=(--force --sign "${PULSE_APPLICATION_IDENTITY:--}")
if [[ -n ${PULSE_APPLICATION_IDENTITY:-} ]]; then
  signing+=(--options runtime --timestamp)
fi
codesign "${signing[@]}" "$bundle/Contents/Helpers/CodexPulseLauncher"
codesign "${signing[@]}" "$bundle"
codesign --verify --deep --strict "$bundle"
mkdir -p "$output"
ditto --norsrc "$bundle" "$output/Codex Pulse.app"
