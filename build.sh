#!/bin/bash
set -eu
cd "$(dirname "$0")"
staging=$(mktemp -d)
trap '/bin/rm -r "$staging"' EXIT
bundle="$staging/Codex Pulse.app"
mkdir -p "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/Info.plist"
swiftc -O -swift-version 5 *.swift -o "$bundle/Contents/MacOS/CodexPulse"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
mkdir -p build
ditto --norsrc "$bundle" "build/Codex Pulse.app"
