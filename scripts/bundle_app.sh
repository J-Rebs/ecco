#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/dist/Ecco.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
RUNTIME_DIR="$RES_DIR/runtime"

"$ROOT/scripts/fetch_runtime.sh"
"$ROOT/scripts/build.sh" --release

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RUNTIME_DIR"

cp "$ROOT/.build/swiftc/Ecco" "$MACOS_DIR/Ecco"
chmod +x "$MACOS_DIR/Ecco"

cp -P "$ROOT"/runtime-cache/bin/* "$RUNTIME_DIR/"
chmod +x "$RUNTIME_DIR/llama-server"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Ecco</string>
    <key>CFBundleExecutable</key>
    <string>Ecco</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ecco.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Ecco</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Ecco uses your microphone so you can talk directly to your private local Liquid AI companion.</string>
</dict>
</plist>
PLIST

ICONSET_TMP="$(mktemp -d)"
ICONSET_DIR="$ICONSET_TMP/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

SDK="$(xcrun --show-sdk-path)"
swiftc -sdk "$SDK" -target arm64-apple-macos13.0 -framework AppKit - -o "$ICONSET_TMP/genicon" <<'SWIFT'
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = size * 0.06
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let corner = size * 0.22
    let path = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.173, green: 0.290, blue: 0.431, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.071, green: 0.200, blue: 0.337, alpha: 1.0)
    )!
    gradient.draw(in: path, angle: -55)

    // Warm limestone-porcelain chat mark
    let bubbleRect = NSRect(x: size * 0.23, y: size * 0.27, width: size * 0.54, height: size * 0.44)
    let bubble = NSBezierPath(roundedRect: bubbleRect, xRadius: size * 0.14, yRadius: size * 0.14)
    NSColor(calibratedRed: 0.984, green: 0.976, blue: 0.961, alpha: 0.97).setFill()
    bubble.fill()

    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: size * 0.34, y: size * 0.29))
    tail.line(to: NSPoint(x: size * 0.26, y: size * 0.18))
    tail.line(to: NSPoint(x: size * 0.44, y: size * 0.29))
    tail.close()
    tail.fill()

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: outDir.appendingPathComponent(name))
}
SWIFT
"$ICONSET_TMP/genicon" "$ICONSET_DIR"

iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_TMP"

echo "Signing Ecco.app (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"

echo "Bundled $APP_DIR"
du -sh "$APP_DIR"
