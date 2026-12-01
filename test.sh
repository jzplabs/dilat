#!/bin/zsh
# Build and run the pure-logic tests and the icon drawing tests (no GUI, no caffeinate started).
set -euo pipefail

HERE="${0:A:h}"
mkdir -p "$HERE/out"
# Module cache in the temp dir (the default user cache may be read-only in a sandbox).
MODCACHE="${TMPDIR:-/tmp}/dilat-modcache"
mkdir -p "$MODCACHE"

xcrun swiftc -swift-version 5 -module-cache-path "$MODCACHE" \
  "$HERE/src/Core.swift" "$HERE/src/Fun.swift" "$HERE/src/PuyatLines.swift" "$HERE/src/Icons.swift" \
  "$HERE/src/SelfTest.swift" "$HERE/tests/main.swift" \
  -o "$HERE/out/CoreTests"

"$HERE/out/CoreTests"
