#!/bin/bash
# Removes FinderGlide completely (your config file is kept unless you pass --purge).
set -uo pipefail

NAME="FinderGlide"
LABEL="local.finderglide"
APP="$HOME/Applications/$NAME.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1
pkill -x "$NAME" >/dev/null 2>&1
rm -f "$AGENT"
rm -rf "$APP"
tccutil reset Accessibility "$LABEL" >/dev/null 2>&1

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$HOME/Library/Application Support/$NAME" "$HOME/Library/Logs/$NAME.log"
  echo "FinderGlide removed, along with its settings and log."
else
  echo "FinderGlide removed. Your settings are still in ~/Library/Application Support/$NAME (run with --purge to delete them too)."
fi
