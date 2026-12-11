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
bundle_id="local.danielpan.codex-pulse"
# Changing the label makes macOS register a new item with the app association.
legacy_label="$bundle_id.launcher"
label="$bundle_id.background"
job="$domain/$label"
agents="$HOME/Library/LaunchAgents"
plist="$agents/$label.plist"
legacy_plist="$agents/$legacy_label.plist"

mkdir -p "$agents"
lock="$legacy_plist.lock"
if ! mkdir "$lock" 2>/dev/null; then
  echo "Could not acquire $lock. If no Pulse installer is running, remove the empty lock directory and try again." >&2
  exit 1
fi
staging=
keep_staging=false
cleanup() {
  if [[ -n "$staging" ]]; then
    if $keep_staging; then
      echo "Saved installation recovery files in $staging" >&2
    else
      rm -rf "$staging"
    fi
  fi
  rmdir "$lock"
}
trap cleanup EXIT

if [[ -e "$app" || -L "$app" ]]; then
  installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)
  if [[ -L "$app" || "$installed_id" != "$bundle_id" ]]; then
    echo "Another item is using $app. Move it before continuing." >&2
    exit 1
  fi
fi

stopped_plists=()
restore_launchers() {
  local stopped_plist
  for stopped_plist in "${stopped_plists[@]:-}"; do
    [[ -f "$stopped_plist" ]] || continue
    launchctl bootstrap "$domain" "$stopped_plist" || true
  done
}

stop_pulse() {
  local service
  for service in "$label" "$legacy_label"; do
    if launchctl print "$domain/$service" >/dev/null 2>&1; then
      if ! launchctl bootout "$domain/$service"; then
        restore_launchers
        echo "Could not stop $service. Try the installation again." >&2
        return 1
      fi
      stopped_plists+=("$agents/$service.plist")
    fi
  done
  if [[ -x "$launcher" ]] && ! "$launcher" --quit; then
    restore_launchers
    echo "Codex Pulse did not exit. Try the installation again." >&2
    return 1
  fi
}

if [[ "${1:-}" == --uninstall ]]; then
  stop_pulse
  rm -f "$plist" "$legacy_plist"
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
plutil -insert AssociatedBundleIdentifiers -string "$bundle_id" "$new_plist"
plutil -insert RunAtLoad -bool true "$new_plist"
plutil -insert KeepAlive -bool true "$new_plist"
plutil -lint "$new_plist"

disabled_services=$(launchctl print-disabled "$domain")
staged_launcher="$staging/Codex Pulse.app/Contents/Helpers/CodexPulseLauncher"
background_disabled() {
  local service=$1 service_plist="$agents/$1.plist" override
  override=$(awk -v label="\"$service\"" '
    $1 == label && $2 == "=>" && ($3 == "disabled" || $3 == "true") { print "disabled" }
  ' <<< "$disabled_services")
  [[ "$override" == disabled ]] ||
    [[ -f "$service_plist" && $("$staged_launcher" --background-status "$service_plist") == requires-approval ]]
}

keep_disabled=false
carry_legacy_disabled=false
if background_disabled "$label"; then
  keep_disabled=true
elif [[ ! -f "$plist" && -f "$legacy_plist" ]] && background_disabled "$legacy_label"; then
  keep_disabled=true
  carry_legacy_disabled=true
fi

start_launcher() {
  if $carry_legacy_disabled; then
    launchctl disable "$job"
  elif ! $keep_disabled; then
    launchctl bootstrap "$domain" "$plist"
  fi
}

retire_legacy_launcher() {
  if [[ -f "$legacy_plist" || -L "$legacy_plist" ]]; then
    mv "$legacy_plist" "$staging/legacy.plist"
  fi
}

if [[ -f "$plist" ]]; then cp "$plist" "$staging/previous.plist"; fi
stop_pulse
if [[ -d "$app" ]] && ! mv "$app" "$staging/previous.app"; then
  restore_launchers
  echo "Could not move the existing Codex Pulse app." >&2
  exit 1
fi

if ! mv "$staging/Codex Pulse.app" "$app" ||
   ! retire_legacy_launcher ||
   ! mv "$new_plist" "$plist" ||
   ! start_launcher; then
  keep_staging=true
  if launchctl print "$job" >/dev/null 2>&1; then launchctl bootout "$job"; fi
  if [[ -d "$app" ]]; then mv "$app" "$staging/failed.app"; fi
  if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
  if [[ -f "$staging/previous.plist" ]]; then
    mv "$staging/previous.plist" "$plist"
  else
    rm -f "$plist"
  fi
  if [[ -f "$staging/legacy.plist" ]]; then mv "$staging/legacy.plist" "$legacy_plist"; fi
  restore_launchers
  keep_staging=false
  echo "Could not install the launcher. Check System Settings > General > Login Items & Extensions." >&2
  exit 1
fi

echo "Installed $app"
if $keep_disabled; then
  echo "Background startup is disabled."
else
  echo "Open Codex to show Pulse. The launcher also picks up Codex if it is already running."
fi
echo "For split-chat detection, use the Pulse menu bar icon > Enable Split Chat Focus…"
