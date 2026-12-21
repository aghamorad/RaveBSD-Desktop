#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
version="$(cat runtime-node.txt)"
mkdir -p vendor-node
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
