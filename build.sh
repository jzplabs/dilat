#!/bin/zsh
# Build "Dilat.app" with xcrun swiftc (no Xcode project needed). Build only:
# nothing is installed, no login item is added, nothing is launched.
set -euo pipefail

HERE="${0:A:h}"
APP="$HERE/out/Dilat.app"
EXE="$APP/Contents/MacOS/Dilat"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Module cache in the temp dir (the default user cache may be read-only in a sandbox).
MODCACHE="${TMPDIR:-/tmp}/dilat-modcache"
mkdir -p "$MODCACHE"

# Universal binary: compile once per architecture into the temp dir, then combine with lipo.
ARCHDIR="${TMPDIR:-/tmp}/dilat-arch"
mkdir -p "$ARCHDIR"
for ARCH in arm64 x86_64; do
  echo "== compiling ($ARCH)"
  xcrun swiftc -O -swift-version 5 -module-cache-path "$MODCACHE" \
    -target "$ARCH-apple-macos13.0" \
    "$HERE/src/Core.swift" "$HERE/src/Fun.swift" "$HERE/src/PuyatLines.swift" "$HERE/src/Icons.swift" \
    "$HERE/src/Animator.swift" "$HERE/src/SelfTest.swift" "$HERE/src/main.swift" \
    -o "$ARCHDIR/Dilat-$ARCH"
done

echo "== lipo (universal)"
xcrun lipo -create "$ARCHDIR/Dilat-arm64" "$ARCHDIR/Dilat-x86_64" -output "$EXE"
xcrun lipo -info "$EXE"

echo "== Info.plist"
cp "$HERE/src/Info.plist" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "== app icon"
cp "$HERE/src/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "== ad-hoc signing"
codesign --force --deep -s - "$APP"
codesign -dv "$APP" 2>&1 | tail -n 12

echo "== built: $APP"
