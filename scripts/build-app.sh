#!/bin/bash
# --dev builds a separately signed, native test copy and never installs it.
set -euo pipefail
cd "$(dirname "$0")/.."
install=false
dev=false
arch=auto
for arg in "$@"; do
    case "$arg" in
        --install) install=true ;;
        --dev) dev=true ;;
        --native|--universal)
            [[ $arch == auto ]] || { echo "Choose one architecture option." >&2; exit 2; }
            arch=${arg#--} ;;
        *) echo "Usage: bash scripts/build-app.sh [--native|--universal] [--dev|--install]" >&2; exit 2 ;;
    esac
done
name=ScreenBridge
executable=ScreenBridge
identifier=local.screenbridge.app
if $dev; then
    if $install; then echo 'Dev cannot replace the installed application.' >&2; exit 2; fi
    name="ScreenBridge Dev"
    executable=ScreenBridgeDev
    identifier+=.dev
    if [[ $arch == auto ]]; then arch=native; fi
fi
APP="$PWD/dist/$name.app"
for pid in $(pgrep -x "$executable" || true); do
    if ! $install && [[ "$(ps -p "$pid" -o comm=)" == /Applications/ScreenBridge.app/Contents/MacOS/ScreenBridge ]] &&
        [[ ! "$APP" -ef /Applications/ScreenBridge.app ]]; then
        continue
    fi
    echo "Quit $name before replacing it. 请先退出正在运行的 $name。" >&2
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
# SwiftPM can reuse a populated .build even when the lock is absent.
python3 -B -I scripts/check_app_services.py
scratch=${SWIFTPM_BUILD_DIR:-"$PWD/.build"}
commit=$(revision)
swift build --disable-automatic-resolution -c release --product ScreenBridge "${archs[@]}"
bin="$(swift build --disable-automatic-resolution -c release --product ScreenBridge "${archs[@]}" --show-bin-path)/ScreenBridge"
python3 -B -I scripts/check_app_services.py --scratch-path "$scratch"
[[ $commit == "$(revision)" ]] || { echo 'Sources changed during build' >&2; exit 1; }

mkdir -p dist
work=$(mktemp -d "$PWD/dist/.build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
# SwiftPM verifies the pinned archive. Copy the intact, universal framework,
# including its signed nested helpers and symlinks, for both app editions.
sparkle=("$scratch/artifacts/swift-app-services-sparkle/Sparkle")
[[ ${#sparkle[@]} == 1 && -f "${sparkle[0]}/LICENSE" ]] || {
    echo "Expected one Sparkle artifact from SwiftPM." >&2
    exit 1
}
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "${sparkle[0]}/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
codesign --verify --deep --strict "$framework"
cp "${sparkle[0]}/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
# Begin AppSparkle license
adapter_license="$scratch/checkouts/swift-app-services-sparkle/LICENSE"
adapter_notice="$app/Contents/Resources/AppSparkle-LICENSE"
adapter_digest=cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30
verify_adapter_notice() {
    [[ -f "$1" && ! -L "$1" && "$(shasum -a 256 < "$1" | awk '{print $1}')" == "$adapter_digest" ]] || {
        echo "Missing or unexpected AppSparkle license" >&2
        exit 1
    }
}
verify_adapter_notice "$adapter_license"
cp "$adapter_license" "$adapter_notice"
verify_adapter_notice "$adapter_notice"
# End AppSparkle license
cp "$bin" "$app/Contents/MacOS/$executable"
# Remove the linker's debug map, which records absolute source and object paths.
# Strip only the bundle copy. SwiftPM keeps its symbols for local debugging.
xcrun strip -S -no_code_signature_warning "$app/Contents/MacOS/$executable"
if [[ $arch == universal ]]; then
    slices=$(lipo -archs "$app/Contents/MacOS/$executable")
    [[ " $slices " == *" arm64 "* && " $slices " == *" x86_64 "* ]] || {
        echo "Expected a universal build. Found $slices" >&2
        exit 1
    }
fi
cp LICENSE NOTICE "$app/Contents/Resources/"
if $dev; then
    swift scripts/make-icon.swift --dev "$app/Contents/Resources/AppIcon.icns"
else
    cp Resources/AppIcon.icns "$app/Contents/Resources/"
fi
cp -R Sources/ScreenBridge/Resources/*.lproj "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>$executable</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleName</key><string>$name</string>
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
# ScreenBridge schedules its own checks. Sparkle only handles user-requested
# installs, and only official builds receive a feed and a verification key.
if ! $dev && [[ "$repository" == fangbinwei/ScreenBridge ]]; then
    key=$(cat Resources/SparklePublicKey.txt)
    [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid Sparkle public key" >&2; exit 1; }
    info="$app/Contents/Info.plist"
    plutil -insert SUFeedURL -string https://screenbridge.nicelittle.app/appcast.xml "$info"
    plutil -insert SUPublicEDKey -string "$key" "$info"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$info"
    plutil -insert SURequireSignedFeed -bool YES "$info"
    plutil -insert SURequireFeedBundleIdentifier -bool YES "$info"
    plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$info"
    plutil -insert SUAllowsPackageUpdates -bool NO "$info"
    plutil -insert SUEnableAutomaticChecks -bool NO "$info"
    plutil -insert SUAllowsAutomaticUpdates -bool NO "$info"
    plutil -insert SUAutomaticallyUpdate -bool NO "$info"
    plutil -insert SUEnableSystemProfiling -bool NO "$info"
fi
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
