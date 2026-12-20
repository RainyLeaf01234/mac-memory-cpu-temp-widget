#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
NAME="MacMemoryCPUTempWidget-$VER-arm64"

./build.sh
rm -rf "build/$NAME" "build/$NAME.zip"
mkdir -p "build/$NAME"
cp -R build/MacMemoryCPUTempWidget.app "build/$NAME/"
cp install-prebuilt.sh "build/$NAME/"
ditto -c -k --noextattr --norsrc --keepParent "build/$NAME" "build/$NAME.zip"
echo "packaged build/$NAME.zip"
shasum -a 256 "build/$NAME.zip"
