#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}"
MODULE_CACHE="$ROOT_DIR/.build/average-drain-module-cache"
TEST_BINARY="$ROOT_DIR/.build/average-drain-regression"

mkdir -p "$MODULE_CACHE"

swiftc \
  -parse-as-library \
  -sdk "$SDKROOT" \
  -target arm64-apple-macosx13.0 \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT_DIR/Sources/Battary/Models/PowerSourceType.swift" \
  "$ROOT_DIR/Sources/Battary/Models/BatteryHealthDetails.swift" \
  "$ROOT_DIR/Sources/Battary/Models/BatterySnapshot.swift" \
  "$ROOT_DIR/Sources/Battary/Models/BatteryStats.swift" \
  "$ROOT_DIR/Sources/Battary/Support/AppMetadata.swift" \
  "$ROOT_DIR/Sources/Battary/Services/PMSetLogReader.swift" \
  "$ROOT_DIR/Sources/Battary/Stores/BatteryHistoryStore.swift" \
  "$ROOT_DIR/Tests/Regression/AverageDrainRegression.swift" \
  -o "$TEST_BINARY"

"$TEST_BINARY" "$@"
