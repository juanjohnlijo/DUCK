#!/bin/bash
# Production build of DUCK: universal (Apple Silicon + Intel) release app and a drag-to-install DMG.
# Output goes to dist/; the development build in build/ is not touched.
# Requires: Xcode command-line tools, Rust with aarch64-apple-darwin and x86_64-apple-darwin targets.
#   rustup target add aarch64-apple-darwin x86_64-apple-darwin
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT/Info.plist")
DIST="$ROOT/dist"; WORK="$DIST/.work"; APP="$DIST/DUCK.app"
DMG="$DIST/DUCK-v$VERSION-macOS.dmg"
rm -rf "$WORK" "$APP" "$DMG"; mkdir -p "$WORK"

echo "▸ Rust core (arm64 + x86_64)"
# Strip local paths (home folder, checkout location) from panic/location strings in the binary.
# (CARGO_ENCODED_RUSTFLAGS: flags separated by 0x1f, so paths with spaces survive.)
US=$'\x1f'
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME/.cargo/registry/src=crates$US--remap-path-prefix=$ROOT=duck$US--remap-path-prefix=$HOME=~"
for T in aarch64-apple-darwin x86_64-apple-darwin; do
  (cd "$ROOT/core" && cargo build --release --quiet --target "$T")
done

echo "▸ Swift app (arm64 + x86_64)"
for A in arm64:aarch64 x86_64:x86_64; do
  SA=${A%%:*}; RA=${A##*:}
  swiftc -O -whole-module-optimization -swift-version 5 \
    -target "$SA-apple-macos14.4" \
    -import-objc-header "$ROOT/core/include/duck_core.h" \
    -L "$ROOT/core/target/$RA-apple-darwin/release" -lduck_core \
    -framework CoreAudio -framework AudioToolbox -framework ServiceManagement -framework AppKit -framework SwiftUI \
    "$ROOT"/app/Sources/*.swift -o "$WORK/DUCK-$SA"
done

echo "▸ Bundle"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$WORK/DUCK-arm64" "$WORK/DUCK-x86_64" -output "$APP/Contents/MacOS/DUCK"
strip -x "$APP/Contents/MacOS/DUCK"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/app/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Sign (ad-hoc — no Apple Developer ID, not notarised)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "▸ DMG"
STAGE="$WORK/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$STAGE/.background"
swift "$ROOT/tools/make-dmg-background.swift" "$STAGE/.background/background.png" >/dev/null
RW="$WORK/rw.dmg"
hdiutil create -quiet -srcfolder "$STAGE" -volname "DUCK $VERSION" -fs HFS+ -format UDRW -size 40m "$RW"
MNT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\//{print $NF}')
# Window layout: app on the left, Applications on the right, arrow background.
osascript <<OSA || echo "  (Finder layout skipped: allow Terminal to control Finder for the styled window)"
tell application "Finder"
  tell disk "$(basename "$MNT")"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 540}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.png"
    set position of item "DUCK.app" of container window to {170, 200}
    set position of item "Applications" of container window to {490, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
cp "$ROOT/app/AppIcon.icns" "$MNT/.VolumeIcon.icns" && SetFile -a C "$MNT" 2>/dev/null || true
rm -rf "$MNT/.fseventsd" "$MNT/.Trashes"; sync; hdiutil detach -quiet "$MNT"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -rf "$WORK"
(cd "$DIST" && shasum -a 256 "$(basename "$DMG")") | tee "$DMG.sha256"
echo "✓ $APP"
echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
