#!/bin/bash
# Installs a prebuilt FinderGlide.app from a release archive into ~/Applications and enables login start.
set -euo pipefail

NAME="FinderGlide"
LABEL="local.finderglide"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_APP="$HERE/$NAME.app"
APP="$HOME/Applications/$NAME.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGFILE="$HOME/Library/Logs/$NAME.log"
DOMAIN="gui/$(id -u)"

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
tccutil reset Accessibility "$LABEL" >/dev/null 2>&1 || true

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

cat <<DONE

Done. FinderGlide is installed and running.

ONE MORE STEP (needed again after every reinstall):
  macOS will ask for Accessibility permission. Click "Open System Settings", then switch
  FinderGlide on under Privacy & Security > Accessibility. Nothing moves until you do.

  Log    : $LOGFILE
  Remove : bash "$HERE/uninstall.sh"
DONE
