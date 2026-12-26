#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

WORK="$(mktemp -d /private/tmp/ravebsd-tests.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

"$SWIFTC" \
  -parse-as-library \
  -warnings-as-errors \
  -sdk "$SDK" \
  -target "arm64-apple-macosx13.0" \
  -module-cache-path "$WORK/ModuleCache" \
  -o "$WORK/RaveBSDTests" \
  "$ROOT_DIR/RaveBSD/Sources/Models.swift" \
  "$ROOT_DIR/RaveBSD/Sources/Theme.swift" \
  "$ROOT_DIR/RaveBSD/Sources/AppState.swift" \
  "$ROOT_DIR/RaveBSD/Sources/Core/"*.swift \
  "$ROOT_DIR/RaveBSD/Tests/RaveBSDTests.swift"

RAVE_TEST_NODE="$(command -v node)" "$WORK/RaveBSDTests"
