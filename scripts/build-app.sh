#!/bin/bash
# Build a universal app with Xcode or a native one with Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
install=false
arch=auto
for arg in "$@"; do
    case "$arg" in
        --install) install=true ;;
        --native|--universal)
            [[ $arch == auto ]] || { echo "Choose one architecture option." >&2; exit 2; }
            arch=${arg#--} ;;
        *) echo "Usage: bash scripts/build-app.sh [--native|--universal] [--install]" >&2; exit 2 ;;
    esac
done
APP="$PWD/dist/ScreenBridge.app"
for pid in $(pgrep -x ScreenBridge || true); do
    if ! $install && [[ "$(ps -p "$pid" -o comm=)" == /Applications/ScreenBridge.app/Contents/MacOS/ScreenBridge ]] &&
        [[ ! "$APP" -ef /Applications/ScreenBridge.app ]]; then
        continue
    fi
    echo 'Quit ScreenBridge before replacing the running app. 请先退出正在运行的 ScreenBridge 再覆盖应用。' >&2
    exit 1
done

if [[ $arch != native ]] && /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    arch=universal
    archs=(--arch arm64 --arch x86_64)
elif [[ $arch == universal ]]; then
    echo "Select a full Xcode installation for --universal, or build with --native." >&2
    exit 1
else
    archs=(--arch "$(uname -m)")
fi
version=$(sed -n '1p' VERSION)
build=$(sed -n '2p' VERSION)
part='(0|[1-9][0-9]{0,8})'
[[ $version =~ ^$part\.$part\.$part$ && $build =~ ^[1-9][0-9]*$ ]] || { echo 'Invalid VERSION' >&2; exit 1; }
repository=${GITHUB_REPOSITORY:-fangbinwei/ScreenBridge}
[[ $repository =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*$ ]] || { echo 'Invalid GitHub repository' >&2; exit 1; }

# An extracted source archive can be inside an unrelated repository.
revision() {
    if [[ $(git rev-parse --show-toplevel 2>/dev/null) != "$(pwd -P)" ]]; then
        echo unknown
    elif [[ -n $(git status --porcelain --untracked-files=all) ]]; then
        echo dirty
    else
        git rev-parse --verify HEAD
    fi
}
commit=$(revision)
swift build -c release --product ScreenBridge "${archs[@]}"
bin="$(swift build -c release --product ScreenBridge "${archs[@]}" --show-bin-path)/ScreenBridge"
[[ $commit == "$(revision)" ]] || { echo 'Sources changed during build' >&2; exit 1; }

mkdir -p dist
work=$(mktemp -d "$PWD/dist/.build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/ScreenBridge.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/ScreenBridge"
# Remove the linker's debug map, which records absolute source and object paths.
# Strip only the bundle copy. SwiftPM keeps its symbols for local debugging.
xcrun strip -S -no_code_signature_warning "$app/Contents/MacOS/ScreenBridge"
if [[ $arch == universal ]]; then
    slices=$(lipo -archs "$app/Contents/MacOS/ScreenBridge")
    [[ " $slices " == *" arm64 "* && " $slices " == *" x86_64 "* ]] || {
        echo "Expected a universal build. Found $slices" >&2
        exit 1
    }
fi
cp Resources/AppIcon.icns LICENSE NOTICE "$app/Contents/Resources/"
cp -R Sources/ScreenBridge/Resources/*.lproj "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>ScreenBridge</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.screenbridge.app</string>
<key>CFBundleName</key><string>ScreenBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>ScreenBridgeCommit</key><string>$commit</string>
<key>ScreenBridgeRepository</key><string>$repository</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Keep local Accessibility grants stable across rebuilds when a signing identity exists.
identity=${SCREENBRIDGE_SIGN_IDENTITY:-}
if [[ -z $identity ]]; then
    identity=$(security find-identity -p codesigning 2>/dev/null |
        awk '/"ScreenBridge Local Signing"/ && !found { print $2; found=1 }')
fi
codesign --force --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
if [[ -z $identity || $identity == - ]]; then
    echo 'Ad hoc signature. After an update, you may need to grant Accessibility access again.'
    echo '临时签名。更新后可能需要重新授予辅助功能权限。'
fi
rm -rf "$APP"
mv "$app" "$APP"
printf 'Built %s (%s) %s: %s\n' "$version" "$build" "$commit" "$APP"
if $install; then
    bash scripts/install-app.sh "$APP"
fi
