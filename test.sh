#!/bin/zsh
# Runs the logic checks that don't need windows (Join rules, settings). Needs Xcode command line tools. Run: ./test.sh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 Sources/Settings.swift Sources/JoinRules.swift Tests/main.swift -o build/logic-tests
./build/logic-tests
