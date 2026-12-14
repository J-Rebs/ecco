#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/dist/Ecco.app"
DMG_PATH="$ROOT/dist/Ecco-macOS-arm64.dmg"

if [[ ! -d "$APP_DIR" ]]; then
  "$ROOT/scripts/bundle_app.sh"
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP_DIR" "$STAGE/Ecco.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG_PATH"
hdiutil create -volname "Ecco" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH"

echo "Created $DMG_PATH"
du -sh "$DMG_PATH"
shasum -a 256 "$DMG_PATH"
