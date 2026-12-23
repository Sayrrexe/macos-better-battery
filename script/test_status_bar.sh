#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p .build
# Keep private access in the test extension without exposing the menu button in the app.
cat Sources/Battary/App/StatusBarController.swift Tests/Regression/StatusBarRegression.swift > .build/StatusBarRegression.swift
swiftc -parse-as-library -sdk "${SDKROOT:-$(xcrun --show-sdk-path)}" \
  -module-cache-path .build/clang-module-cache \
  Sources/Battary/{Models,Services,Stores,Support}/*.swift \
  Sources/Battary/{UI/BatteryTheme,App/StatusBarBatteryImageRenderer}.swift \
  .build/StatusBarRegression.swift -o .build/status-bar-regression
.build/status-bar-regression
