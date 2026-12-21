#!/bin/bash
# Package the local build and its source alongside the static demo.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/ScreenBridge.app
out=dist/site
files=(LICENSE NOTICE README.md Package.swift Resources Sources Tests/BridgeCoreTests Tests/ScreenBridgeTests Tests/LiveChecks/*.swift Tests/LiveChecks/*.c Tests/LiveChecks/README.md scripts site)
if ! git diff --quiet HEAD -- "${files[@]}"; then
    echo '源码中还有未提交的改动，下载包将与当前提交不符。' >&2
    exit 1
fi
codesign --verify --deep --strict "$app"
mkdir -p "$out"
ditto -c -k --keepParent "$app" "$out/ScreenBridge.zip"
git archive --format=zip --prefix=ScreenBridge/ -o "$out/ScreenBridge-source.zip" HEAD -- "${files[@]}"
sed -e 's|href="#install">查看安装方式|href="ScreenBridge.zip" download>下载 ScreenBridge|' \
    -e 's|<!-- source-download -->|<a class="button primary" href="ScreenBridge-source.zip" download>下载源码</a>|' \
    site/index.html > "$out/index.html"
sed -e 's|安装说明</button>|下载 Mac 版</button>|' \
    -e 's|<!-- LOCAL_DOWNLOADS -->|<a class="btn" href="ScreenBridge.zip" download>下载 ScreenBridge</a><small>本地测试包使用本机签名，未经 Apple 公证。</small>|' \
    -e 's|<!-- LOCAL_SOURCE -->|<a href="ScreenBridge-source.zip" download>下载源码</a>|' \
    site/playground.html > "$out/playground.html"
for page in index.html playground.html; do
    for archive in ScreenBridge.zip ScreenBridge-source.zip; do
        grep -Fq "href=\"$archive\" download" "$out/$page"
    done
done
echo "$out/index.html"
