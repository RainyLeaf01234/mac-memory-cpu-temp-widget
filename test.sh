#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
swiftc -swift-version 5 \
    Sources/Model.swift \
    Sources/MemorySampler.swift \
    Sources/TempSampler.swift \
    Tests/main.swift \
    -o build/CoreTests
./build/CoreTests
