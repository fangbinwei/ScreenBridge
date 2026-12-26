#!/bin/bash
# Prepare release assets locally. No remote calls, uploads or tag creation.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n '1p' VERSION)
part='(0|[1-9][0-9]{0,8})'
if [[ ${1:-} != "v$version" || ! $version =~ ^$part\.$part\.$part$ ]]; then
    echo "Expected tag v$version from VERSION." >&2
    exit 1
fi
bash scripts/build-site.sh
out=dist/release
mkdir -p "$out"
app="ScreenBridge-$version-universal.zip"
source="ScreenBridge-$version-source.zip"
cp dist/site/ScreenBridge.zip "$out/$app"
cp dist/site/ScreenBridge-source.zip "$out/$source"
cd "$out"
shasum -a 256 "$app" "$source" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
