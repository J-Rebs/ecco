#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(xcrun --show-sdk-path)"
BUILD_DIR="$ROOT/.build/swiftc"

OPT_FLAG=""
RUN_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --release) OPT_FLAG="-O" ;;
    --test) RUN_TESTS=1 ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

mkdir -p "$BUILD_DIR"

echo "Building EccoCore ($SDK)..."
swiftc -sdk "$SDK" -target arm64-apple-macos13.0 $OPT_FLAG \
  -module-name EccoCore \
  -framework MapKit \
  -framework CoreLocation \
  -emit-module -emit-module-path "$BUILD_DIR/EccoCore.swiftmodule" \
  -emit-library -static \
  -parse-as-library \
  "$ROOT"/Sources/EccoCore/*.swift \
  -o "$BUILD_DIR/libEccoCore.a"

echo "Building EccoApp..."
swiftc -sdk "$SDK" -target arm64-apple-macos13.0 $OPT_FLAG \
  -parse-as-library \
  -framework AVFoundation \
  -framework CoreSpotlight \
  -framework MapKit \
  -framework CoreLocation \
  -I "$BUILD_DIR" \
  "$BUILD_DIR/libEccoCore.a" \
  "$ROOT"/Sources/EccoApp/*.swift \
  -o "$BUILD_DIR/Ecco"

if [[ "$RUN_TESTS" -eq 1 ]]; then
  echo "Building & running EccoTests..."
  swiftc -sdk "$SDK" -target arm64-apple-macos13.0 \
    -framework AVFoundation \
    -framework CoreSpotlight \
    -framework MapKit \
    -framework CoreLocation \
    -I "$BUILD_DIR" \
    "$BUILD_DIR/libEccoCore.a" \
    "$ROOT"/Sources/EccoTests/main.swift \
    -o "$BUILD_DIR/EccoTests"
  "$BUILD_DIR/EccoTests"
fi
