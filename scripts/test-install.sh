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
printf '#!/bin/bash\nexit 1\n' > "$fixture/bin/pgrep"
printf '#!/bin/bash\nexit "$open_status"\n' > "$fixture/bin/open"
chmod +x "$fixture/bin/"*
export PATH="$fixture/bin:$PATH"
app=dist/ScreenBridge.app
dest="$fixture/Apps/ScreenBridge.app"
install_copy() { open_status="$1" bash "$fixture/install.sh" "$app"; }
install_copy 0
codesign --verify --deep --strict "$dest"
touch "$dest/old-marker"
if install_copy 1; then echo 'Expected launch failure' >&2; exit 1; fi
test -f "$dest/old-marker"
install_copy 0
test ! -f "$dest/old-marker"
mv "$dest" "$dest.safe"
ln -s "$dest.safe" "$dest"
if install_copy 0; then echo 'Expected symlink rejection' >&2; exit 1; fi
test -L "$dest"
echo 'Install, rollback, replacement and symlink check passed.'
