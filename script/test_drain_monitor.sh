#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p .build
swiftc -parse-as-library -sdk "${SDKROOT:-$(xcrun --show-sdk-path)}" \
  -module-cache-path .build/clang-module-cache \
  Sources/Battary/{Models,Services,Stores,Support}/*.swift \
  Tests/Regression/{DrainMonitor,ProcessUsage}Regression.swift \
  -o .build/drain-monitor-regression
.build/drain-monitor-regression
