#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

bash "$ROOT_DIR/script/fetch_node.sh"

BUILD_DIR="$ROOT_DIR/.build"
APP="$BUILD_DIR/RaveBSD.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/runtime" "$APP/Contents/Resources/engine"

SOURCES=(
  "$ROOT_DIR/RaveBSD/Sources/Models.swift"
  "$ROOT_DIR/RaveBSD/Sources/Theme.swift"
  "$ROOT_DIR/RaveBSD/Sources/AppState.swift"
  "$ROOT_DIR/RaveBSD/Sources/RaveBSDApp.swift"
  "$ROOT_DIR"/RaveBSD/Sources/Core/*.swift
  "$ROOT_DIR"/RaveBSD/Sources/UI/*.swift
)

"$SWIFTC" \
  -parse-as-library \
  -warnings-as-errors \
  -file-prefix-map "$ROOT_DIR=/src/RaveBSD" \
  -O \
  -sdk "$SDK" \
  -target "arm64-apple-macosx13.0" \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  -o "$APP/Contents/MacOS/RaveBSD" \
  "${SOURCES[@]}"

cp "$ROOT_DIR/RaveBSD/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/AppIcon-1024.png" "$APP/Contents/Resources/AppIcon-1024.png"
cp "$ROOT_DIR/vendor-node/node-arm64" "$APP/Contents/Resources/runtime/node"
chmod +x "$APP/Contents/Resources/runtime/node"

node "$ROOT_DIR/script/stage-engine.mjs" "$APP/Contents/Resources/engine"
(cd "$APP/Contents/Resources/engine" && npm ci --include=optional --ignore-scripts --no-audit --no-fund --bin-links=false && node -e "require('playwright');require('playwright-core')")

COMMIT_SHA="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
/usr/libexec/PlistBuddy -c "Add :RaveBSDSourceCommit string $COMMIT_SHA" "$APP/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :RaveBSDSourceCommit $COMMIT_SHA" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :RaveBSDEngineCommit string 1ce8cc34d87946561b6377846cb8f6e989eadddf" "$APP/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :RaveBSDEngineCommit 1ce8cc34d87946561b6377846cb8f6e989eadddf" "$APP/Contents/Info.plist"

chmod +x "$APP/Contents/MacOS/RaveBSD"
codesign --force --deep --sign - "$APP" >/dev/null
echo "Built $APP"
