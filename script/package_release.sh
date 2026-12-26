#!/usr/bin/env bash
# Builds universal (arm64 + x86_64) and arm64 shippable RaveBSD.app bundles
# with embedded standalone Node.js v24 and verified book search engine, plus
# SHA256SUMS.txt for checking manual downloads.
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


# Never empty Distribution: it may already hold a reviewed Windows ZIP or earlier release.
# Build into a private sibling, then expose the complete set with one directory rename.
mkdir -p "$DIST_DIR"
FINAL_DIR="$DIST_DIR/mac-$VERSION"
if [[ -e "$FINAL_DIR" || -L "$FINAL_DIR" ]]; then
  echo "Refusing to overwrite an existing Mac candidate: $FINAL_DIR" >&2; exit 1
fi
WORK_ROOT="$(mktemp -d "$DIST_DIR/.ravebsd-stage.XXXXXX")"
cleanup() { rm -rf "$WORK_ROOT"; }
trap cleanup EXIT
DIST_DIR="$WORK_ROOT/finished"
mkdir "$DIST_DIR"
UNIVERSAL_APP="$DIST_DIR/RaveBSD.app"
ARM_APP="$DIST_DIR/RaveBSD-arm64.app"

bash "$ROOT_DIR/script/fetch_node.sh"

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
  -file-prefix-map "$ROOT_DIR=/src/RaveBSD" \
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

  ditto "$WORK_ROOT/engine" "$dest/Contents/Resources/engine"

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

mkdir "$WORK_ROOT/engine"
node "$ROOT_DIR/script/stage-engine.mjs" "$WORK_ROOT/engine"
(cd "$WORK_ROOT/engine" && npm ci --include=optional --ignore-scripts --no-audit --no-fund --bin-links=false && node -e "require('playwright');require('playwright-core')")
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
# RENAME_EXCL makes the checked whole-directory publish atomic and no-replace.
python3 - "$DIST_DIR" "$FINAL_DIR" <<'PYCODE'
import ctypes, os, sys
lib = ctypes.CDLL(None, use_errno=True)
if lib.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 4) != 0:
    raise OSError(ctypes.get_errno(), "Cannot expose completed release without replacing an existing candidate")
PYCODE
test ! -e "$DIST_DIR" || { echo "Candidate destination changed. Existing files preserved." >&2; exit 1; }
echo "Packaged RaveBSD $VERSION: $FINAL_DIR"
ls -lh "$FINAL_DIR"
cat "$FINAL_DIR/SHA256SUMS.txt"
