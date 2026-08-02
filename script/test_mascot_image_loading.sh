#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}"
MODULE_CACHE="$ROOT_DIR/.build/mascot-image-module-cache"
TEST_BINARY="$ROOT_DIR/.build/mascot-image-regression"
TEST_ASSET="$ROOT_DIR/Sources/Battary/Resources/Mascots/cat-healthy.png"

mkdir -p "$MODULE_CACHE"

swiftc \
  -parse-as-library \
  -sdk "$SDKROOT" \
  -target arm64-apple-macosx13.0 \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT_DIR/Sources/Battary/UI/CatMascotImageLoader.swift" \
  "$ROOT_DIR/Tests/Regression/MascotImageLoadingRegression.swift" \
  -o "$TEST_BINARY"

"$TEST_BINARY" "$TEST_ASSET"
