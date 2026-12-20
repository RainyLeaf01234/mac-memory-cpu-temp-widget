#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
swiftc -O -swift-version 5 \
    Sources/Model.swift \
    Sources/MemorySampler.swift \
    Sources/TempSampler.swift \
    Sources/CardView.swift \
    Sources/AppDelegate.swift \
    Sources/main.swift \
    -o build/MacMemoryCPUTempWidget

APP=build/MacMemoryCPUTempWidget.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/MacMemoryCPUTempWidget "$APP/Contents/MacOS/MacMemoryCPUTempWidget"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "built $APP"
