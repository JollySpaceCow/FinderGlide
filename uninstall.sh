#!/bin/bash
# Removes Finder Glider completely, and the old FinderGlide too if it's still around.
# Your settings are kept unless you pass --purge.
set -uo pipefail

DOMAIN="gui/$(id -u)"
PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

remove_one() {
  local name="$1" app_name="$2" label="$3"
  launchctl bootout "$DOMAIN/$label" >/dev/null 2>&1
  pkill -x "$name" >/dev/null 2>&1
  rm -f "$HOME/Library/LaunchAgents/$label.plist"
  rm -rf "$HOME/Applications/$app_name.app"
  tccutil reset Accessibility "$label" >/dev/null 2>&1
  if [ "$PURGE" = 1 ]; then
    rm -rf "$HOME/Library/Application Support/$name" "$HOME/Library/Logs/$name.log"
  fi
}

remove_one "FinderGlider" "Finder Glider" "local.finderglider"
remove_one "FinderGlide" "FinderGlide" "local.finderglide"

if [ "$PURGE" = 1 ]; then
  echo "Finder Glider removed, along with its settings and log."
else
  echo "Finder Glider removed. Your settings are still in ~/Library/Application Support/FinderGlider (run with --purge to delete them too)."
fi
