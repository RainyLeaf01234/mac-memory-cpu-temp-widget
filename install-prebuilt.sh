#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

LABEL=local.macmemorycputempwidget
APP=~/Applications/MacMemoryCPUTempWidget.app
PLIST=~/Library/LaunchAgents/$LABEL.plist
DOMAIN="gui/$(id -u)"
SRC="$PWD/MacMemoryCPUTempWidget.app"

if [[ "${1:-}" == "uninstall" ]]; then
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    rm -rf "$APP"
    echo "uninstalled $LABEL"
    exit 0
fi

if [[ ! -d "$SRC" ]]; then
    echo "找不到 $SRC，请在解压出来的目录里运行这个脚本" >&2
    exit 1
fi
if [[ "$(uname -m)" != "arm64" ]]; then
    echo "只支持 Apple Silicon（arm64）" >&2
    exit 1
fi
VER=$(sw_vers -productVersion)
if (( ${VER%%.*} < 26 )); then
    echo "需要 macOS 26.0 及以上，当前是 $VER" >&2
    exit 1
fi

mkdir -p ~/Applications ~/Library/LaunchAgents

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
pkill -x MacMemoryCPUTempWidget 2>/dev/null || true
sleep 0.3
rm -rf "$APP"
cp -R "$SRC" "$APP"
# ad-hoc 签名没公证，下载带的 quarantine 会让首次启动被 Gatekeeper 拦，卸掉
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP/Contents/MacOS/MacMemoryCPUTempWidget</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF

launchctl bootstrap "$DOMAIN" "$PLIST"
echo "installed $APP"
echo "login autostart: $PLIST"
