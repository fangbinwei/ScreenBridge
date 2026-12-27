#!/bin/bash
# Exercise the real installer in a temporary folder, without launching an app.
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d "${TMPDIR:-/tmp}/screenbridge-install.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
mkdir "$fixture/Apps" "$fixture/bin"
sed 's|/Applications/|$fixture/Apps/|g' scripts/install-app.sh > "$fixture/install.sh"
# Guard the test against any future code that changes its install path.
grep -q '^dest=\$fixture/Apps/ScreenBridge.app$' "$fixture/install.sh"
! grep -q /Applications "$fixture/install.sh" || exit 1
export fixture
printf '#!/bin/bash\n[[ $2 == "${mock_running:-}" ]]\n' > "$fixture/bin/pgrep"
printf '#!/bin/bash\nexit "$open_status"\n' > "$fixture/bin/open"
chmod +x "$fixture/bin/"*
export PATH="$fixture/bin:$PATH"
check_sparkle() {
    local bundle="$1" info="$1/Contents/Info.plist" framework="$1/Contents/Frameworks/Sparkle.framework"
    local binary="$1/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$info")"
    test -L "$framework/Versions/Current"
    test -x "$framework/Autoupdate"
    test -x "$framework/Updater.app/Contents/MacOS/Updater"
    test -s "$bundle/Contents/Resources/Sparkle-LICENSE"
    otool -L "$binary" | grep -F '@rpath/Sparkle.framework/' >/dev/null
    otool -l "$binary" | grep -F 'path @executable_path/../Frameworks ' >/dev/null
    if [[ "$2" == dev || ${GITHUB_REPOSITORY:-fangbinwei/ScreenBridge} != fangbinwei/ScreenBridge ]]; then
        if plutil -extract SUFeedURL raw "$info" >/dev/null 2>&1 ||
            plutil -extract SUPublicEDKey raw "$info" >/dev/null 2>&1; then
            echo "Found release updater settings in an unofficial app." >&2
            exit 1
        fi
        return
    fi
    test "$(plutil -extract SUFeedURL raw "$info")" = https://screenbridge.nicelittle.app/appcast.xml
    test "$(plutil -extract SUPublicEDKey raw "$info")" = "$(cat Resources/SparklePublicKey.txt)"
    for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
        test "$(plutil -extract "$key" raw "$info")" = true
    done
    test "$(plutil -extract SUSignedFeedFailureExpirationInterval raw "$info")" = 0
    for key in SUAllowsPackageUpdates SUEnableAutomaticChecks SUAllowsAutomaticUpdates SUAutomaticallyUpdate SUEnableSystemProfiling; do
        test "$(plutil -extract "$key" raw "$info")" = false
    done
}
app=dist/ScreenBridge.app
dest="$fixture/Apps/ScreenBridge.app"
install_copy() { open_status="$1" bash "$fixture/install.sh" "$app"; }
install_copy 0
codesign --verify --deep --strict "$dest"
check_sparkle "$dest" release
touch "$dest/old-marker"
if mock_running=ScreenBridgeDev install_copy 0; then echo 'Installed during a Dev session' >&2; exit 1; fi
test -f "$dest/old-marker"
if [[ ${1:-} == --dev ]]; then
    dev='dist/ScreenBridge Dev.app'
    codesign --verify --deep --strict "$dev"
    check_sparkle "$dev" dev
    test "$(plutil -extract CFBundleIdentifier raw "$dev/Contents/Info.plist")" = local.screenbridge.app.dev
    test -x "$dev/Contents/MacOS/ScreenBridgeDev"
    if cmp -s "$dev/Contents/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"; then
        echo 'Missing Dev badge' >&2
        exit 1
    fi
    if open_status=0 bash "$fixture/install.sh" "$dev"; then echo 'Installed Dev as release' >&2; exit 1; fi
    test -f "$dest/old-marker"
fi
if install_copy 1; then echo 'Expected launch failure' >&2; exit 1; fi
test -f "$dest/old-marker"
install_copy 0
test ! -f "$dest/old-marker"
mv "$dest" "$dest.safe"
ln -s "$dest.safe" "$dest"
if install_copy 0; then echo 'Expected symlink rejection' >&2; exit 1; fi
test -L "$dest"
echo 'Install, rollback, replacement and symlink check passed.'
