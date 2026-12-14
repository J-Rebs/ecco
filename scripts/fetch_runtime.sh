#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE_DIR="$ROOT/runtime-cache"
BIN_DIR="$CACHE_DIR/bin"
TAG="b13267"
ARCHIVE="llama-${TAG}-bin-macos-arm64.tar.gz"
URL="https://github.com/ggml-org/llama.cpp/releases/download/${TAG}/${ARCHIVE}"

if [[ -x "$BIN_DIR/llama-server" ]]; then
  echo "Embedded llama-server already cached at $BIN_DIR/llama-server"
  exit 0
fi

mkdir -p "$CACHE_DIR/extract" "$BIN_DIR"
echo "Downloading llama.cpp runtime ($ARCHIVE)..."
curl -fL --progress-bar "$URL" -o "$CACHE_DIR/$ARCHIVE"

tar -xzf "$CACHE_DIR/$ARCHIVE" -C "$CACHE_DIR/extract"

SERVER_BIN="$(find "$CACHE_DIR/extract" -type f -name "llama-server" | head -n 1 || true)"
if [[ -z "$SERVER_BIN" ]]; then
  echo "Error: llama-server not found in $ARCHIVE" >&2
  exit 1
fi

cp -P "$SERVER_BIN" "$BIN_DIR/llama-server"
chmod +x "$BIN_DIR/llama-server"

while IFS= read -r lib; do
  cp -P "$lib" "$BIN_DIR/"
done < <(find "$CACHE_DIR/extract" \( -type f -o -type l \) \( -name "*.dylib" -o -name "*.metal" \))

rm -rf "$CACHE_DIR/extract" "$CACHE_DIR/$ARCHIVE"
echo "Cached standalone runtime in $BIN_DIR:"
ls -lh "$BIN_DIR"
