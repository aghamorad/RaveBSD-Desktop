#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
version="$(cat runtime-node.txt)"
mkdir -p vendor-node
# An explicit offline QA mode may reuse only the exact binary slices and notice
# from the independently verified 2.2.1 distribution (Node 24.24.0).
# Normal release builds still fetch and validate pinned upstream archives.
if [[ -n "${RAVE_QA_OFFLINE_NODE_DIR:-}" ]]; then
  [[ "$version" == 24.24.0 ]] || { echo "Reviewed offline runtime version differs" >&2; exit 1; }
  cache="$(cd "$RAVE_QA_OFFLINE_NODE_DIR" && pwd -P)"
  (cd "$cache" && shasum -a 256 -c "$root/runtime-node-binary-sha256.txt")
  for name in node-arm64 node-x64 node-universal Node-LICENSE.txt; do
    [[ -f "$cache/$name" && ! -L "$cache/$name" ]] || { echo "Missing or linked reviewed runtime file: $name" >&2; exit 1; }
    cp "$cache/$name" "vendor-node/$name"
  done
  (cd vendor-node && shasum -a 256 -c "$root/runtime-node-binary-sha256.txt")
  archs="$(lipo -archs vendor-node/node-universal)"
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "Missing reviewed universal slice" >&2; exit 1; }
  chmod +x vendor-node/node-*
  exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
for arch in arm64 x64; do
  name="node-v$version-darwin-$arch"
  curl --retry 3 -fsSL "https://nodejs.org/dist/v$version/$name.tar.gz" -o "$name.tar.gz"
  grep -F "  $name.tar.gz" "$root/runtime-node-sha256.txt" | shasum -a 256 -c
  tar -xzf "$name.tar.gz" "$name/bin/node" "$name/LICENSE"
  cp "$name/bin/node" "$root/vendor-node/node-$arch"
  cp "$name/LICENSE" "$root/vendor-node/Node-LICENSE.txt"
done
lipo -create -output "$root/vendor-node/node-universal" "$root/vendor-node/node-arm64" "$root/vendor-node/node-x64"
chmod +x "$root"/vendor-node/node-*
