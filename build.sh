#!/bin/bash
# Build DUCK.app: Rust core (static lib) + SwiftUI app, ad-hoc signed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/DUCK.app"
CONFIG="${1:-release}"; [ "$CONFIG" = "install" ] && CONFIG=release

echo "▸ Rust core"
(cd "$ROOT/core" && cargo build --release --quiet)

echo "▸ Swift app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SWIFT_FLAGS=(-O -whole-module-optimization)
[ "$CONFIG" = "debug" ] && SWIFT_FLAGS=(-Onone -g)
swiftc "${SWIFT_FLAGS[@]}" \
  -swift-version 5 \
  -target arm64-apple-macos14.4 \
  -import-objc-header "$ROOT/core/include/duck_core.h" \
  -L "$ROOT/core/target/release" -lduck_core \
  -framework CoreAudio -framework AudioToolbox -framework ServiceManagement -framework AppKit -framework SwiftUI \
  "$ROOT"/app/Sources/*.swift \
  -o "$APP/Contents/MacOS/DUCK"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
[ -f "$ROOT/app/AppIcon.icns" ] && cp "$ROOT/app/AppIcon.icns" "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true

echo "▸ Sign (ad-hoc)"
codesign --force --deep --sign - "$APP"
echo "✓ $APP ($(du -sh "$APP" | cut -f1))"

# ./build.sh install  → copy to /Applications (or ~/Applications) and launch.
if [ "${1:-}" = "install" ]; then
  DEST=/Applications; [ -w "$DEST" ] || DEST="$HOME/Applications"; mkdir -p "$DEST"
  pkill -x DUCK 2>/dev/null || true; sleep 0.5
  rm -rf "$DEST/DUCK.app" && cp -R "$APP" "$DEST/"
  echo "✓ Installed to $DEST/DUCK.app"
  open "$DEST/DUCK.app"
fi
