#!/bin/bash
# Stage on the destination volume. Preserve the previous copy on any failed rollback.
set -euo pipefail
dest=/Applications/ScreenBridge.app
work=$(mktemp -d /Applications/.ScreenBridge.XXXXXXXX)
new="$work/ScreenBridge.app"
old="$work/previous.app"
check_app() {
    [[ ! -L $1 && -d $1 && -x $1/Contents/MacOS/ScreenBridge ]] &&
        [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist") == local.screenbridge.app ]]
}
cleanup() {
    if [[ -d $old ]]; then
        if [[ ! -e $dest && ! -L $dest ]]; then mv "$old" "$dest" || true; fi
        if [[ -d $old ]]; then echo "Previous app retained at $old" >&2; return; fi
    fi
    rm -rf "$work"
}
trap cleanup EXIT
check_app "$1"
ditto "$1" "$new"
codesign --verify --deep --strict "$new"
if pgrep -x ScreenBridge >/dev/null || pgrep -x ScreenBridgeDev >/dev/null; then
    echo 'Quit ScreenBridge and ScreenBridge Dev before installing.' >&2
    exit 1
fi
if [[ -e $dest || -L $dest ]]; then
    check_app "$dest" || { echo "Unexpected app at $dest. Leaving it untouched." >&2; exit 1; }
    mv "$dest" "$old"
fi
mv "$new" "$dest"
if ! codesign --verify --deep --strict "$dest" || ! open "$dest"; then
    mv "$dest" "$new"
    exit 1
fi
trap - EXIT
rm -rf "$work"
printf 'Installed: %s\n' "$dest"
