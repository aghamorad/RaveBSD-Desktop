#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
if [[ ! -d "$XCODE_APP" && -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
fi

SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

SOURCES=(
  "$ROOT_DIR/RaveBSD/Sources/Models.swift"
  "$ROOT_DIR/RaveBSD/Sources/Theme.swift"
  "$ROOT_DIR/RaveBSD/Sources/AppState.swift"
  "$ROOT_DIR/RaveBSD/Sources/RaveBSDApp.swift"
  "$ROOT_DIR"/RaveBSD/Sources/Core/*.swift
  "$ROOT_DIR"/RaveBSD/Sources/UI/*.swift
)

MODCACHE="$(mktemp -d /private/tmp/ravebsd-typecheck-cache.XXXXXX)"
trap 'rm -rf "$MODCACHE"' EXIT

echo "Typechecking RaveBSD Swift sources (-warnings-as-errors)..."
"$SWIFTC" \
  -parse-as-library \
  -warnings-as-errors \
  -typecheck \
  -sdk "$SDK" \
  -target "arm64-apple-macosx13.0" \
  -module-cache-path "$MODCACHE" \
  "${SOURCES[@]}"

echo "Typecheck passed (0 warnings, 0 errors)."
