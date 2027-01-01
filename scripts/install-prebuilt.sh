#!/bin/bash
# Installs a prebuilt Finder Glider.app from a release archive into ~/Applications and enables login start.
set -euo pipefail

NAME="FinderGlider"
APP_NAME="Finder Glider"
LABEL="local.finderglider"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_APP="$HERE/$APP_NAME.app"
APP="$HOME/Applications/$APP_NAME.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
SUPPORT="$HOME/Library/Application Support/$NAME"
LOGFILE="$HOME/Library/Logs/$NAME.log"
DOMAIN="gui/$(id -u)"

# Clean up any earlier FinderGlide installation and carry settings across.
OLD_NAME="FinderGlide"
OLD_LABEL="local.finderglide"
OLD_APP="$HOME/Applications/$OLD_NAME.app"
OLD_AGENT="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
OLD_SUPPORT="$HOME/Library/Application Support/$OLD_NAME"
OLD_LOG="$HOME/Library/Logs/$OLD_NAME.log"

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
sed_escape() { printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'; }
xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

[ "$(uname -s)" = "Darwin" ] || die "This installer is for macOS."
[ -d "$SRC_APP" ] || die "Cannot find $SRC_APP. Run this script from the extracted release folder."
[ -f "$HERE/LaunchAgent.plist.template" ] || die "Cannot find LaunchAgent.plist.template next to this script."

say "Stopping any older copy"
launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
pkill -x "$NAME" >/dev/null 2>&1 || true
launchctl bootout "$DOMAIN/$OLD_LABEL" >/dev/null 2>&1 || true
pkill -x "$OLD_NAME" >/dev/null 2>&1 || true
tccutil reset Accessibility "$LABEL" >/dev/null 2>&1 || true
tccutil reset Accessibility "$OLD_LABEL" >/dev/null 2>&1 || true

if [ -f "$OLD_SUPPORT/config.json" ] && [ ! -f "$SUPPORT/config.json" ]; then
  say "Bringing your settings across from FinderGlide"
  mkdir -p "$SUPPORT"
  cp "$OLD_SUPPORT/config.json" "$SUPPORT/config.json"
fi

say "Installing to $APP"
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
rm -rf "$APP"
cp -R "$SRC_APP" "$APP"
# Remove quarantine attributes if macOS flagged the downloaded archive.
xattr -dr com.apple.quarantine "$APP" >/dev/null 2>&1 || true
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

say "Setting it to start at every login"
sed -e "s|__EXEC__|$(sed_escape "$(xml_escape "$APP/Contents/MacOS/$NAME")")|g" \
    -e "s|__LOG__|$(sed_escape "$(xml_escape "$LOGFILE")")|g" \
    "$HERE/LaunchAgent.plist.template" > "$AGENT"
plutil -lint "$AGENT" >/dev/null || die "The LaunchAgent file came out malformed: $AGENT"
launchctl enable "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "$DOMAIN" "$AGENT" \
  || die "launchctl would not load the agent. Try logging out and in again, or check System Settings > General > Login Items & Extensions."

if [ -e "$OLD_APP" ] || [ -e "$OLD_AGENT" ] || [ -e "$OLD_SUPPORT" ] || [ -e "$OLD_LOG" ]; then
  say "Removing the old FinderGlide"
  rm -f "$OLD_AGENT" "$OLD_LOG"
  rm -rf "$OLD_APP" "$OLD_SUPPORT"
fi

cat <<DONE

Done. $APP_NAME is installed and running.

ONE MORE STEP (needed again after every reinstall):
  macOS will ask for Accessibility permission. Click "Open System Settings", then switch
  "$APP_NAME" on under Privacy & Security > Accessibility. Nothing moves until you do.

  Log    : $LOGFILE
  Remove : bash "$HERE/uninstall.sh"
DONE
