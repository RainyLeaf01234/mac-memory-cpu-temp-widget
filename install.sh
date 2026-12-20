#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

LABEL=local.macmemorycputempwidget
APP=~/Applications/MacMemoryCPUTempWidget.app
PLIST=~/Library/LaunchAgents/$LABEL.plist
DOMAIN="gui/$(id -u)"

if [[ "${1:-}" == "uninstall" ]]; then
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    rm -rf "$APP"
    echo "uninstalled $LABEL"
    exit 0
fi

./build.sh
mkdir -p ~/Applications ~/Library/LaunchAgents

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
pkill -x MacMemoryCPUTempWidget 2>/dev/null || true
sleep 0.3
rm -rf "$APP"
cp -R build/MacMemoryCPUTempWidget.app "$APP"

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
