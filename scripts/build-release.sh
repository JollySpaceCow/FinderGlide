#!/bin/bash
# Builds release artefacts for Finder Glider:
#   1. Full Universal app bundle (.zip and optional .dmg)
#   2. Core-only (headless, no settings UI) Universal app bundle (.zip)
#   3. SHA-256 checksums file (SHA256SUMS.txt)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$HERE/dist"
VERSION="1.0.0"
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"
SKIP_DMG=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      VERSION="${2#v}"
      shift 2
      ;;
    --build-number)
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --out)
      DIST="$2"
      shift 2
      ;;
    --skip-dmg)
      SKIP_DMG=1
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

[ "$(uname -s)" = "Darwin" ] || { echo "macOS is required to build Finder Glider." >&2; exit 1; }
command -v swiftc >/dev/null 2>&1 || { echo "swiftc not found." >&2; exit 1; }
command -v lipo >/dev/null 2>&1 || { echo "lipo not found." >&2; exit 1; }
command -v codesign >/dev/null 2>&1 || { echo "codesign not found." >&2; exit 1; }

# Regenerate AppIcon.icns from AppIcon.png if available so the icon is always up to date.
if [ -f "$HERE/Resources/AppIcon.png" ] && command -v iconutil >/dev/null 2>&1; then
  bash "$HERE/scripts/make-icon.sh" "$HERE/Resources/AppIcon.png" "$HERE/Resources/AppIcon.icns"
fi

rm -rf "$DIST"
mkdir -p "$DIST"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

build_universal_binary() {
  local out_bin="$1"
  shift
  local sources=("$@")

  swiftc -O -swift-version 5 -target arm64-apple-macos13.0 -o "$TMP/bin-arm64" "${sources[@]}"
  swiftc -O -swift-version 5 -target x86_64-apple-macos13.0 -o "$TMP/bin-x86_64" "${sources[@]}"
  lipo -create "$TMP/bin-arm64" "$TMP/bin-x86_64" -output "$out_bin"
  rm -f "$TMP/bin-arm64" "$TMP/bin-x86_64"
}

package_app_bundle() {
  local bin_path="$1"
  local bundle_dir="$2"
  local variant_note="${3:-}"

  rm -rf "$bundle_dir"
  mkdir -p "$bundle_dir/Contents/MacOS" "$bundle_dir/Contents/Resources"
  cp "$bin_path" "$bundle_dir/Contents/MacOS/FinderGlider"
  chmod +x "$bundle_dir/Contents/MacOS/FinderGlider"
  cp "$HERE/Resources/Info.plist" "$bundle_dir/Contents/Info.plist"
  if [ -f "$HERE/Resources/AppIcon.icns" ]; then
    cp "$HERE/Resources/AppIcon.icns" "$bundle_dir/Contents/Resources/AppIcon.icns"
  fi

  if [ -x /usr/libexec/PlistBuddy ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$bundle_dir/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$bundle_dir/Contents/Info.plist"
    if [ -n "$variant_note" ]; then
      /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $variant_note" "$bundle_dir/Contents/Info.plist"
    fi
  fi

  codesign --force --deep --sign - "$bundle_dir"
}

CORE_SOURCES=("$HERE/Sources/Agent.swift" "$HERE/Sources/Placement.swift")
FULL_SOURCES=("${CORE_SOURCES[@]}" "$HERE/Sources/SettingsUI.swift" "$HERE/Sources/main.swift")
LITE_SOURCES=("${CORE_SOURCES[@]}" "$HERE/Fallback/main.swift")

echo "==> Building Full Universal binary (arm64 + x86_64) for v$VERSION"
build_universal_binary "$TMP/FinderGlider-full" "${FULL_SOURCES[@]}"
FULL_STAGE="$TMP/stage-full"
mkdir -p "$FULL_STAGE"
package_app_bundle "$TMP/FinderGlider-full" "$FULL_STAGE/Finder Glider.app"
cp "$HERE/README.md" "$FULL_STAGE/README.md"
cp "$HERE/scripts/install-prebuilt.sh" "$FULL_STAGE/install-prebuilt.sh"
cp "$HERE/uninstall.sh" "$FULL_STAGE/uninstall.sh"
cp "$HERE/Resources/LaunchAgent.plist.template" "$FULL_STAGE/LaunchAgent.plist.template"
chmod +x "$FULL_STAGE/install-prebuilt.sh" "$FULL_STAGE/uninstall.sh"

FULL_ZIP="$DIST/FinderGlider-v${VERSION}-macOS-Universal.zip"
FULL_ARCHIVE_DIR="$TMP/FinderGlider-v${VERSION}-macOS-Universal"
mkdir -p "$FULL_ARCHIVE_DIR"
cp -R "$FULL_STAGE/"* "$FULL_ARCHIVE_DIR/"
(cd "$TMP" && ditto -c -k --sequesterRsrc --keepParent "FinderGlider-v${VERSION}-macOS-Universal" "$FULL_ZIP")

if [ "$SKIP_DMG" -eq 0 ] && command -v hdiutil >/dev/null 2>&1; then
  echo "==> Creating DMG installer"
  DMG_STAGE="$TMP/dmg-stage"
  mkdir -p "$DMG_STAGE"
  cp -R "$FULL_STAGE/Finder Glider.app" "$DMG_STAGE/Finder Glider.app"
  ln -s /Applications "$DMG_STAGE/Applications"
  cp "$HERE/README.md" "$DMG_STAGE/README.md"
  DMG_OUT="$DIST/FinderGlider-v${VERSION}-macOS-Universal.dmg"
  hdiutil create -volname "Finder Glider $VERSION" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
fi

echo "==> Building Core-only Universal binary (headless, no UI) for v$VERSION"
build_universal_binary "$TMP/FinderGlider-core" "${LITE_SOURCES[@]}"
CORE_STAGE="$TMP/FinderGlider-Core-v${VERSION}-macOS-Universal"
mkdir -p "$CORE_STAGE"
package_app_bundle "$TMP/FinderGlider-core" "$CORE_STAGE/Finder Glider.app" "Finder Glider Core"
cp "$HERE/README.md" "$CORE_STAGE/README.md"
cp "$HERE/scripts/install-prebuilt.sh" "$CORE_STAGE/install-prebuilt.sh"
cp "$HERE/uninstall.sh" "$CORE_STAGE/uninstall.sh"
cp "$HERE/Resources/LaunchAgent.plist.template" "$CORE_STAGE/LaunchAgent.plist.template"
chmod +x "$CORE_STAGE/install-prebuilt.sh" "$CORE_STAGE/uninstall.sh"

CORE_ZIP="$DIST/FinderGlider-Core-v${VERSION}-macOS-Universal.zip"
(cd "$TMP" && ditto -c -k --sequesterRsrc --keepParent "FinderGlider-Core-v${VERSION}-macOS-Universal" "$CORE_ZIP")

echo "==> Writing SHA256SUMS.txt"
(cd "$DIST" && find . -maxdepth 1 -type f ! -name 'SHA256SUMS.txt' -exec basename {} \; | sort | xargs shasum -a 256 > SHA256SUMS.txt)

echo "==> Release artefacts in $DIST:"
ls -lh "$DIST"
