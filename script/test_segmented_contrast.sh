#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT_DIR/Sources/Battary/UI/BatteryPopoverView.swift"

if grep -q "\.pickerStyle(.segmented)" "$SOURCE"; then
  echo "Native segmented pickers can render black text on dark popover chrome."
  exit 1
fi

grep -q "SegmentedControlPalette.foreground(isSelected: true)" "$SOURCE"
grep -q "SegmentedControlPalette.foreground(isSelected: false)" "$SOURCE"
