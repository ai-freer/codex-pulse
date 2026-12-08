#!/bin/bash
set -euo pipefail

case "${1:-}" in
  ""|--uninstall|--from-package) ;;
  *) echo "Usage: $0 [--uninstall]" >&2; exit 2 ;;
esac
if [[ $(uname -s) != Darwin || $(id -u) == 0 ]]; then
  echo "Run this in Terminal as a regular macOS user." >&2
  exit 1
fi

project_dir=$(cd "$(dirname "$0")" && pwd)
app="$HOME/Applications/Codex Pulse.app"
launcher="$app/Contents/Helpers/CodexPulseLauncher"
domain="gui/$(id -u)"
label="local.danielpan.codex-pulse.launcher"
job="$domain/$label"
plist="$HOME/Library/LaunchAgents/$label.plist"

mkdir -p "$HOME/Library/LaunchAgents"
lock="$plist.lock"
if ! mkdir "$lock" 2>/dev/null; then
  echo "Could not acquire $lock. If no Pulse installer is running, remove the empty lock directory and try again." >&2
  exit 1
fi
staging=
cleanup() {
  if [[ -n "$staging" ]]; then rm -rf "$staging"; fi
  rmdir "$lock"
}
trap cleanup EXIT

if [[ -e "$app" || -L "$app" ]]; then
  installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)
  if [[ -L "$app" || "$installed_id" != "local.danielpan.codex-pulse" ]]; then
    echo "Another item is using $app. Move it before continuing." >&2
    exit 1
  fi
fi

unload_launcher() {
  if launchctl print "$job" >/dev/null 2>&1; then
    launchctl bootout "$job"
  fi
}

stop_pulse() {
  unload_launcher
  if [[ -x "$launcher" ]] && ! "$launcher" --quit; then
    if [[ -f "$plist" ]]; then launchctl bootstrap "$domain" "$plist" || true; fi
    echo "Codex Pulse did not exit. Try the installation again." >&2
    return 1
  fi
}

if [[ "${1:-}" == --uninstall ]]; then
  stop_pulse
  rm -f "$plist"
  rm -rf "$app"
  echo "Codex Pulse was uninstalled. Your preferences were kept."
  exit 0
fi

if [[ $(sw_vers -productVersion | cut -d. -f1) -lt 14 ]]; then
  echo "Codex Pulse requires macOS 14 or later." >&2
  exit 1
fi
if [[ ${1:-} != --from-package ]] && ! xcrun --find swiftc >/dev/null 2>&1; then
  xcode-select --install
  echo "Finish installing the Xcode Command Line Tools, then run this installer again." >&2
  exit 1
fi
launchctl print "$domain" >/dev/null

mkdir -p "$HOME/Applications"
staging=$(mktemp -d "$HOME/Applications/.codex-pulse.XXXXXX")
if [[ ${1:-} == --from-package ]]; then
  ditto -x -k "$project_dir/Pulse.zip" "$staging"
  codesign --verify --deep --strict "$staging/Codex Pulse.app"
else
  "$project_dir/build.sh" "$staging"
fi

new_plist="$staging/launcher.plist"
plutil -create xml1 "$new_plist"
plutil -insert Label -string "$label" "$new_plist"
plutil -insert ProgramArguments -json '[]' "$new_plist"
plutil -insert ProgramArguments.0 -string "$launcher" "$new_plist"
plutil -insert RunAtLoad -bool true "$new_plist"
plutil -insert KeepAlive -bool true "$new_plist"
plutil -lint "$new_plist"

if [[ -f "$plist" ]]; then cp "$plist" "$staging/previous.plist"; fi
stop_pulse
if [[ -d "$app" ]] && ! mv "$app" "$staging/previous.app"; then
  if [[ -f "$plist" ]]; then launchctl bootstrap "$domain" "$plist" || true; fi
  echo "Could not move the existing Codex Pulse app." >&2
  exit 1
fi

if ! mv "$staging/Codex Pulse.app" "$app" ||
   ! mv "$new_plist" "$plist" ||
   ! launchctl bootstrap "$domain" "$plist"; then
  unload_launcher
  if [[ -d "$app" ]]; then mv "$app" "$staging/failed.app"; fi
  if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
  if [[ -f "$staging/previous.plist" ]]; then
    mv "$staging/previous.plist" "$plist"
    launchctl bootstrap "$domain" "$plist" || true
  else
    rm -f "$plist"
  fi
  echo "Could not install the launcher. Check System Settings > General > Login Items & Extensions." >&2
  exit 1
fi

echo "Installed $app"
echo "Open Codex to show Pulse. The launcher also picks up Codex if it is already running."
echo "For split-chat detection, use the Pulse menu bar icon > Enable Split Chat Focus…"
