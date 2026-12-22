#!/bin/bash
# Package the local build and its source alongside the static demo.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/ScreenBridge.app
out=dist/site
files=(LICENSE NOTICE README.md README.zh-CN.md CHANGELOG.md docs/localization.md Package.swift Resources Sources Tests/BridgeCoreTests Tests/ScreenBridgeTests Tests/LiveChecks/*.swift Tests/LiveChecks/*.c Tests/LiveChecks/README.md scripts site)
if [[ -n "$(git status --porcelain --untracked-files=all -- "${files[@]}")" ]]; then
    echo 'Commit source changes first. 源码中还有未提交的改动，下载包将与当前提交不符。' >&2
    exit 1
fi
codesign --verify --deep --strict "$app"
mkdir -p "$out"
# A plain unzip must not leave AppleDouble files in the sealed bundle.
stage=$(mktemp -d "${TMPDIR:-/tmp}/ScreenBridge-site.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/ScreenBridge.zip"
unzip -q "$stage/ScreenBridge.zip" -d "$stage"
codesign --verify --deep --strict "$stage/ScreenBridge.app"
mv "$stage/ScreenBridge.zip" "$out/ScreenBridge.zip"
git archive --format=zip --prefix=ScreenBridge/ -o "$out/ScreenBridge-source.zip" HEAD -- "${files[@]}"
python3 scripts/render-site.py --output "$out" --downloads "$@"
echo "$out/index.html"
