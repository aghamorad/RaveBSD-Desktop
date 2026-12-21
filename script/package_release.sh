#!/usr/bin/env bash
# Builds universal (arm64 + x86_64) and arm64 shippable RaveBSD.app bundles
# with embedded standalone Node.js v24 and verified book search engine, plus
# SHA256SUMS.txt for 1-click in-app self-updates.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/Distribution"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$ROOT_DIR/RaveBSD/Info.plist")"

XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
if [[ ! -d "$XCODE_APP" && -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
MIN_MACOS="13.0"

if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
  echo "Packaging needs Xcode.app in /Applications." >&2
  exit 1
fi

bash "$ROOT_DIR/script/fetch_node.sh"

# Ensure node_modules exists for engine bundling
if [[ ! -d "$ROOT_DIR/node_modules" ]]; then
  echo "node_modules missing; installing optional playwright dependency..."
  (cd "$ROOT_DIR" && npm ci --ignore-scripts)
fi

UNIVERSAL_APP="$DIST_DIR/RaveBSD.app"
ARM_APP="$DIST_DIR/RaveBSD-arm64.app"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

WORK_ROOT="$(mktemp -d /private/tmp/ravebsd-release.XXXXXX)"
cleanup() { rm -rf "$WORK_ROOT"; }
trap cleanup EXIT

SOURCES=(
  "$ROOT_DIR/RaveBSD/Sources/Models.swift"
  "$ROOT_DIR/RaveBSD/Sources/Theme.swift"
  "$ROOT_DIR/RaveBSD/Sources/AppState.swift"
  "$ROOT_DIR/RaveBSD/Sources/RaveBSDApp.swift"
  "$ROOT_DIR"/RaveBSD/Sources/Core/*.swift
  "$ROOT_DIR"/RaveBSD/Sources/UI/*.swift
)

build_slice() {
  local arch="$1" out="$2"
  echo "Compiling $arch slice..."
  "$SWIFTC" \
    -parse-as-library \
    -warnings-as-errors \
    -O \
    -sdk "$SDK" \
    -target "${arch}-apple-macosx${MIN_MACOS}" \
    -module-cache-path "$WORK_ROOT/ModuleCache-$arch" \
    -o "$out" \
    "${SOURCES[@]}"
}

stage_app() {
  local dest="$1" binary="$2" node_bin="$3"
  rm -rf "$dest"
  mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources/runtime" "$dest/Contents/Resources/engine"
  cp "$binary" "$dest/Contents/MacOS/RaveBSD"
  cp "$ROOT_DIR/RaveBSD/Info.plist" "$dest/Contents/Info.plist"
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$dest/Contents/Resources/AppIcon.icns"
  cp "$ROOT_DIR/Resources/AppIcon-1024.png" "$dest/Contents/Resources/AppIcon-1024.png"
  cp "$node_bin" "$dest/Contents/Resources/runtime/node"
  chmod +x "$dest/Contents/Resources/runtime/node"

  for item in src public test package.json package-lock.json node_modules; do
    cp -R "$ROOT_DIR/$item" "$dest/Contents/Resources/engine/$item"
  done

  local commit_sha
  commit_sha="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  /usr/libexec/PlistBuddy -c "Add :RaveBSDSourceCommit string $commit_sha" "$dest/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :RaveBSDSourceCommit $commit_sha" "$dest/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :RaveBSDEngineCommit string 1ce8cc34d87946561b6377846cb8f6e989eadddf" "$dest/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :RaveBSDEngineCommit 1ce8cc34d87946561b6377846cb8f6e989eadddf" "$dest/Contents/Info.plist"

  mkdir -p "$dest/Contents/Resources/notices"
  cp "$ROOT_DIR/LICENSE" "$dest/Contents/Resources/notices/RaveBSD-LICENSE.txt"
  cp "$ROOT_DIR/vendor-node/Node-LICENSE.txt" "$dest/Contents/Resources/notices/Node-LICENSE.txt"
  chmod +x "$dest/Contents/MacOS/RaveBSD"
  codesign --force --deep --sign - "$dest" >/dev/null 2>&1
}

build_slice arm64 "$WORK_ROOT/RaveBSD-arm64"
build_slice x86_64 "$WORK_ROOT/RaveBSD-x86_64"

echo "Fusing universal RaveBSD binary..."
lipo -create -output "$WORK_ROOT/RaveBSD-universal" \
  "$WORK_ROOT/RaveBSD-arm64" "$WORK_ROOT/RaveBSD-x86_64"
lipo -info "$WORK_ROOT/RaveBSD-universal"

stage_app "$UNIVERSAL_APP" "$WORK_ROOT/RaveBSD-universal" "$ROOT_DIR/vendor-node/node-universal"
stage_app "$ARM_APP" "$WORK_ROOT/RaveBSD-arm64" "$ROOT_DIR/vendor-node/node-arm64"

(
  cd "$DIST_DIR"
  ditto -c -k --sequesterRsrc --keepParent "RaveBSD.app" "RaveBSD-${VERSION}-universal.zip"
  # Temporarily rename RaveBSD-arm64.app -> RaveBSD.app inside a subdir so the arm64 zip unpacks as RaveBSD.app
  mkdir -p arm64-stage
  cp -R "RaveBSD-arm64.app" "arm64-stage/RaveBSD.app"
  (cd arm64-stage && ditto -c -k --sequesterRsrc --keepParent "RaveBSD.app" "../RaveBSD-${VERSION}-arm64.zip")
  rm -rf arm64-stage
  shasum -a 256 "RaveBSD-${VERSION}-universal.zip" "RaveBSD-${VERSION}-arm64.zip" > SHA256SUMS.txt
)

echo
echo "Packaged RaveBSD $VERSION:"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
