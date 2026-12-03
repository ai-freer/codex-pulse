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
swiftc -O -swift-version 5 *.swift -o "$bundle/Contents/MacOS/CodexPulse"
swiftc -O -swift-version 5 Launcher/main.swift -o "$bundle/Contents/Helpers/CodexPulseLauncher"
codesign --force --sign - "$bundle/Contents/Helpers/CodexPulseLauncher"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
mkdir -p "$output"
ditto --norsrc "$bundle" "$output/Codex Pulse.app"
