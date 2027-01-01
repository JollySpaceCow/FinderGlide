#!/bin/bash
# Finder Glider installer: builds the app from source, installs it, and starts it at every login.
# Safe to run again any time (it replaces the old copy). If you had the earlier "FinderGlide"
# installed, this removes it and brings your settings across.
set -euo pipefail

NAME="FinderGlider"          # executable, settings folder and log file (no spaces)
APP_NAME="Finder Glider"     # what you see in the Applications folder and System Settings
LABEL="local.finderglider"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HOME/Applications/$APP_NAME.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
SUPPORT="$HOME/Library/Application Support/$NAME"
LOGFILE="$HOME/Library/Logs/$NAME.log"
DOMAIN="gui/$(id -u)"

# The app used to be called FinderGlide. These are the pieces of that version to clear away.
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
command -v swiftc >/dev/null 2>&1 || die "No Swift compiler found. Run 'xcode-select --install', let it finish, then run this again."
command -v codesign >/dev/null 2>&1 || die "codesign not found (it comes with the Xcode command line tools: xcode-select --install)."
[ -f "$HERE/Sources/main.swift" ] || die "Can't find Sources/main.swift. Run this script from inside the FinderGlider folder."

CORE=("$HERE/Sources/Agent.swift" "$HERE/Sources/Placement.swift")
FULL=("${CORE[@]}" "$HERE/Sources/SettingsUI.swift" "$HERE/Sources/main.swift")
LITE=("${CORE[@]}" "$HERE/Fallback/main.swift")

say "Building (about 30 seconds)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
FLAVOUR="full"
if ! swiftc -O -swift-version 5 -o "$BUILD/$NAME" "${FULL[@]}"; then
  printf '\nThe settings window failed to build (the error is above).\nBuilding the core glider without it, so you still end up with something that works...\n'
  FLAVOUR="core"
  swiftc -O -swift-version 5 -o "$BUILD/$NAME" "${LITE[@]}" \
    || die "The build failed. Copy the error text above and paste it back to Claude. Nothing has been changed on your Mac."
fi

say "Stopping any older copy"
launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
pkill -x "$NAME" >/dev/null 2>&1 || true
launchctl bootout "$DOMAIN/$OLD_LABEL" >/dev/null 2>&1 || true
pkill -x "$OLD_NAME" >/dev/null 2>&1 || true
# A rebuilt app has a new signature, so macOS forgets the old Accessibility tick. Clear it so the new copy asks cleanly.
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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$NAME" "$APP/Contents/MacOS/$NAME"
cp "$HERE/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$HERE/Resources/AppIcon.icns" ]; then
  cp "$HERE/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - "$APP" || die "Signing the app failed (see the message above)."

say "Setting it to start at every login"
sed -e "s|__EXEC__|$(sed_escape "$(xml_escape "$APP/Contents/MacOS/$NAME")")|g" \
    -e "s|__LOG__|$(sed_escape "$(xml_escape "$LOGFILE")")|g" \
    "$HERE/Resources/LaunchAgent.plist.template" > "$AGENT"
plutil -lint "$AGENT" >/dev/null || die "The LaunchAgent file came out malformed: $AGENT"
launchctl enable "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "$DOMAIN" "$AGENT" \
  || die "launchctl would not load the agent. Try logging out and in again, or check System Settings > General > Login Items & Extensions."

# Only now that the new one is running, remove the old FinderGlide files.
if [ -e "$OLD_APP" ] || [ -e "$OLD_AGENT" ] || [ -e "$OLD_SUPPORT" ] || [ -e "$OLD_LOG" ]; then
  say "Removing the old FinderGlide"
  rm -f "$OLD_AGENT" "$OLD_LOG"
  rm -rf "$OLD_APP" "$OLD_SUPPORT"
fi

if [ "$FLAVOUR" = "core" ]; then
cat <<DONE

Installed, but WITHOUT the settings window (it failed to build; see the error above).
The glider itself works. Paste the first error to Claude and the window can be fixed.
Settings are in ~/Library/Application Support/$NAME/config.json
DONE
else
cat <<DONE

Done. $APP_NAME is installed and running.

ONE MORE STEP (needed again after every reinstall):
  macOS will ask for Accessibility permission. Click "Open System Settings", then switch
  "$APP_NAME" on under Privacy & Security > Accessibility. Nothing moves until you do.

Then:
  - Press Cmd+N in Finder and watch the window glide into place.
  - Click the little window icon in the menu bar > Settings... to change the size and position.

  Log    : $LOGFILE
  Remove : bash "$HERE/uninstall.sh"
DONE
fi
