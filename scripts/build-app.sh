#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if pgrep -x ScreenBridge >/dev/null; then
    printf '%s\n' '请先退出 ScreenBridge 再构建，避免运行中的应用与磁盘签名不一致。' >&2
    exit 1
fi
swift build -c release --product ScreenBridge
APP="$PWD/dist/ScreenBridge.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/ScreenBridge "$APP/Contents/MacOS/ScreenBridge"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ScreenBridge</string>
<key>CFBundleIdentifier</key><string>local.screenbridge.app</string>
<key>CFBundleName</key><string>ScreenBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.14</string>
<key>CFBundleVersion</key><string>16</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
SCREENBRIDGE_SIGN_IDENTITY="${SCREENBRIDGE_SIGN_IDENTITY:--}"
codesign --force --sign "$SCREENBRIDGE_SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
printf 'Built: %s\n' "$APP"
if [ "$SCREENBRIDGE_SIGN_IDENTITY" = '-' ]; then
    printf '%s\n' '注意：本次为临时签名。代码更新后，旧辅助功能授权可能失效；需要在系统设置里移除旧条目，再添加当前 app。'
fi
