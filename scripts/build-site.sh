#!/bin/bash
# Both ZIPs must describe the same clean checkout. For a public Pages site use
# scripts/render-site.py --repository OWNER/REPO --release vX.Y.Z instead.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/ScreenBridge.app
out=dist/site
commit=$(git rev-parse --verify HEAD)
check_tree() {
    local status
    status=$(git status --porcelain --untracked-files=all)
    if [[ -n $status || $(git rev-parse HEAD) != "$commit" ]]; then
        echo 'Commit source changes first. 请先提交源码改动，确保安装包与源码一致。' >&2
        exit 1
    fi
}
check_tree
version=$(sed -n '1p' VERSION)
build=$(sed -n '2p' VERSION)
verify() {
    local bundle="$1" info="$1/Contents/Info.plist"
    codesign --verify --deep --strict "$bundle"
    if [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info") != local.screenbridge.app ||
          $(/usr/libexec/PlistBuddy -c 'Print :ScreenBridgeCommit' "$info") != "$commit" ||
          $(/usr/libexec/PlistBuddy -c 'Print :ScreenBridgeRepository' "$info") != "${GITHUB_REPOSITORY:-fangbinwei/ScreenBridge}" ||
          $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info") != "$version" ||
          $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info") != "$build" ]]; then
        echo 'Stale build. Run bash scripts/build-app.sh --universal for this commit.' >&2
        exit 1
    fi
    slices=$(lipo -archs "$bundle/Contents/MacOS/ScreenBridge")
    [[ " $slices " == *" arm64 "* && " $slices " == *" x86_64 "* ]] || {
        echo "Expected a universal build. Found $slices" >&2
        exit 1
    }
    cmp LICENSE "$bundle/Contents/Resources/LICENSE"
    cmp NOTICE "$bundle/Contents/Resources/NOTICE"
    local licenses=("${SWIFTPM_BUILD_DIR:-.build}/artifacts/swift-app-services-sparkle/Sparkle"/LICENSE)
    test "${#licenses[@]}" -eq 1
    cmp "${licenses[0]}" "$bundle/Contents/Resources/Sparkle-LICENSE"
    local framework="$bundle/Contents/Frameworks/Sparkle.framework"
    test -L "$framework/Versions/Current"
    test -x "$framework/Autoupdate"
    test -x "$framework/Updater.app/Contents/MacOS/Updater"
    if [[ ${GITHUB_REPOSITORY:-fangbinwei/ScreenBridge} == fangbinwei/ScreenBridge ]]; then
        test "$(plutil -extract SUPublicEDKey raw "$info")" = "$(cat Resources/SparklePublicKey.txt)"
    fi
}
verify "$app"
python3 scripts/check-privacy.py --executable "$app/Contents/MacOS/ScreenBridge"
stage=$(mktemp -d dist/.site.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/site"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/site/ScreenBridge.zip"
unzip -q "$stage/site/ScreenBridge.zip" -d "$stage"
verify "$stage/ScreenBridge.app"
git archive --format=zip --prefix=ScreenBridge/ -o "$stage/site/ScreenBridge-source.zip" "$commit" -- \
    .gitignore LICENSE NOTICE README.md README.zh-CN.md CHANGELOG.md CONTRIBUTING.md SECURITY.md \
    VERSION docs/guide.md docs/guide.zh-CN.md docs/display-arrangement.md docs/localization.md docs/releasing.md \
    docs/assets Package.swift Package.resolved Resources Sources \
    Tests/BridgeCoreTests Tests/ScreenBridgeTests Tests/LiveChecks/*.swift Tests/LiveChecks/*.c Tests/LiveChecks/README.md scripts site
python3 scripts/render-site.py --output "$stage/site" --downloads "$@"
check_tree
if [[ -e $out ]]; then mv "$out" "$stage/old"; fi
if ! mv "$stage/site" "$out"; then
    if [[ -d $stage/old ]]; then mv "$stage/old" "$out"; fi
    exit 1
fi
echo "$out/index.html"
