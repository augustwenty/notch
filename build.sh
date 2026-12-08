#!/bin/zsh
# Builds build/Notch.app (universal: Apple Silicon + Intel). Usage: ./build.sh [run|install|package]
#   run      build, then (re)launch from build/
#   install  build, copy to /Applications, launch from there
#   package  build, then create build/Notch-<version>.dmg for installing on other Macs
set -euo pipefail
cd "${0:A:h}"

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/Notch"
APP=build/Notch.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Notch"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Sign with a stable identity so the Full Disk Access grant survives rebuilds
# (an ad-hoc signature changes every build and macOS forgets the permission).
IDENTITY=${NOTCH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}
if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
else
  echo "warning: no signing identity; ad-hoc signing (re-grant Full Disk Access after each build)"
  codesign --force --sign - "$APP"
fi
echo "Built $APP"

case "${1:-}" in
  run)
    pkill -x Notch || true
    open "$APP" ;;
  install)
    pkill -x Notch || true
    rm -rf /Applications/Notch.app
    cp -R "$APP" /Applications/
    open /Applications/Notch.app ;;
  package)
    VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
    STAGE=build/dmg
    DMG="build/Notch-$VERSION.dmg"
    rm -rf "$STAGE" "$DMG"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    cp Resources/INSTALL.txt "$STAGE/Read Me First.txt"
    hdiutil create -volname "Notch $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
    rm -rf "$STAGE"
    [[ -n "$IDENTITY" ]] && codesign --force --sign "$IDENTITY" "$DMG"
    echo "Packaged $DMG" ;;
esac
