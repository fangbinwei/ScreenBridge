#!/bin/bash
# Build dist/ScreenBridge.app. With --install, also copy it to /Applications (so it
# appears in Apps/Spotlight and can be opened from the Dock) and open that copy.
set -euo pipefail
cd "$(dirname "$0")/.."
INSTALL=false
[ "${1:-}" = "--install" ] && INSTALL=true
# Building a separate dist copy is safe while the installed app is running.
# Refuse to overwrite a live bundle or a process we cannot identify.
APP="$PWD/dist/ScreenBridge.app"
for pid in $(pgrep -x ScreenBridge || true); do
    if ! $INSTALL && [[ "$(ps -p "$pid" -o comm=)" == /Applications/ScreenBridge.app/Contents/MacOS/ScreenBridge ]] &&
        [[ ! "$APP" -ef /Applications/ScreenBridge.app ]]; then
        continue
    fi
    echo 'Quit ScreenBridge before replacing the running app. 请先退出正在运行的 ScreenBridge 再覆盖应用。' >&2
    exit 1
done
# One binary for Apple silicon and Intel Macs.
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product ScreenBridge "${ARCHS[@]}"
BIN="$(swift build -c release --product ScreenBridge "${ARCHS[@]}" --show-bin-path)/ScreenBridge"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ScreenBridge"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # scripts/make-icon.swift
rm -rf "$APP/Contents/Resources/"*.lproj
cp -R Sources/ScreenBridge/Resources/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>ScreenBridge</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.screenbridge.app</string>
<key>CFBundleName</key><string>ScreenBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.0</string>
<key>CFBundleVersion</key><string>40</string>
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
    printf '%s\n' 'This build uses ad hoc signing. After a rebuild, you may need to grant Accessibility access again. Run scripts/make-signing-identity.sh to create a local signing identity.' \
        '本次使用临时签名。重新构建后可能需要再次授予辅助功能权限。可运行 scripts/make-signing-identity.sh 创建本机签名证书。'
fi
if $INSTALL; then
    # Same identifier and signing certificate, so the Accessibility grant still applies.
    rm -rf /Applications/ScreenBridge.app
    cp -R "$APP" /Applications/ScreenBridge.app
    printf 'Installed: %s\n' /Applications/ScreenBridge.app
    open /Applications/ScreenBridge.app
fi
