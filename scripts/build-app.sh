#!/bin/bash
# Build dist/ScreenBridge.app. With --install, also copy it to /Applications (so it
# appears in Apps/Spotlight and can be opened from the Dock) and open that copy.
set -euo pipefail
cd "$(dirname "$0")/.."
INSTALL=false
[ "${1:-}" = "--install" ] && INSTALL=true
if pgrep -x ScreenBridge >/dev/null; then
    printf '%s\n' '请先退出 ScreenBridge 再构建，避免运行中的应用与磁盘签名不一致。' >&2
    exit 1
fi
# One binary for Apple silicon and Intel Macs.
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product ScreenBridge "${ARCHS[@]}"
BIN="$(swift build -c release --product ScreenBridge "${ARCHS[@]}" --show-bin-path)/ScreenBridge"
APP="$PWD/dist/ScreenBridge.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ScreenBridge"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # scripts/make-icon.swift
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ScreenBridge</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.screenbridge.app</string>
<key>CFBundleName</key><string>ScreenBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.1</string>
<key>CFBundleVersion</key><string>39</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# A stable identity keeps the Accessibility grant across rebuilds (TCC matches the
# designated requirement: identifier + certificate). Create one with
# scripts/make-signing-identity.sh; otherwise fall back to an ad-hoc signature.
if [ -z "${SCREENBRIDGE_SIGN_IDENTITY:-}" ]; then
    SCREENBRIDGE_SIGN_IDENTITY=$(security find-identity -p codesigning 2>/dev/null \
        | awk '/"ScreenBridge Local Signing"/ { print $2; exit }')
fi
SCREENBRIDGE_SIGN_IDENTITY="${SCREENBRIDGE_SIGN_IDENTITY:--}"
codesign --force --sign "$SCREENBRIDGE_SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
printf 'Built: %s\n' "$APP"
if [ "$SCREENBRIDGE_SIGN_IDENTITY" = '-' ]; then
    printf '%s\n' '注意：本次为临时签名，代码更新后旧辅助功能授权会失效。运行 scripts/make-signing-identity.sh 创建本机签名证书可避免。'
fi
if $INSTALL; then
    # Same identifier and signing certificate, so the Accessibility grant still applies.
    rm -rf /Applications/ScreenBridge.app
    cp -R "$APP" /Applications/ScreenBridge.app
    printf 'Installed: %s\n' /Applications/ScreenBridge.app
    open /Applications/ScreenBridge.app
fi
