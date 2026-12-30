#!/bin/bash
# Run the local checks without launching either app or using release credentials.
set -euo pipefail
cd "$(dirname "$0")/.."

usage='Usage: bash scripts/preflight.sh [--release]'
release=false
if [[ $# -eq 1 && $1 == --release ]]; then
    release=true
elif [[ $# -eq 1 && ( $1 == -h || $1 == --help ) ]]; then
    echo "$usage"
    exit 0
elif [[ $# -ne 0 ]]; then
    echo "$usage" >&2
    exit 2
fi

unset SPARKLE_PRIVATE_KEY SCREENBRIDGE_SIGNING_P12 SCREENBRIDGE_SIGNING_PASSWORD
export SCREENBRIDGE_SIGN_IDENTITY=-
if [[ $(git rev-parse --show-toplevel 2>/dev/null) != "$(pwd -P)" ]]; then
    echo 'Run preflight from a ScreenBridge Git checkout.' >&2
    exit 1
fi

if $release; then
    commit=$(git rev-parse --verify HEAD)
    status=$(git status --porcelain --untracked-files=all)
    if [[ -n $status ]]; then
        echo 'Release checks require a clean Git checkout. 发布预检需要干净的 Git 工作区。' >&2
        exit 1
    fi
    # Keep the checkout’s existing dist/ and SwiftPM cache untouched.
    work=$(mktemp -d "${TMPDIR:-/tmp}/screenbridge-preflight.XXXXXXXX")
    work=$(cd "$work" && pwd -P)
    trap 'rm -rf "$work"' EXIT
    git clone --quiet --local --no-hardlinks --no-tags . "$work/ScreenBridge"
    cd "$work/ScreenBridge"
    [[ $(git rev-parse HEAD) == "$commit" ]] || { echo 'HEAD changed during checkout.' >&2; exit 1; }
fi

# UpdateSchedule comes from AppleComponents. See CONTRIBUTING.md for the upstream digest.
schedule=Sources/UpdatePolicy/UpdateSchedule.swift
if [[ ! -f $schedule || -L $schedule || -L Sources/UpdatePolicy || -L Sources ]]; then
    echo 'Expected a local UpdateSchedule source file.' >&2
    exit 1
fi
printf '%s  %s\n' '7eb7a40eb00dd0f8092746e1b5e8931c7fe9dc81f6d60979582096c31b93d668' "$schedule" | shasum -a 256 -c -

echo 'Checking the Git index, website and release workflows…'
git diff --check HEAD
python3 scripts/check-privacy.py
python3 scripts/test-site.py
python3 scripts/test-appcast.py --verify-only
python3 .github/tests/test-release.py
python3 .github/tests/test-retry.py

echo 'Checking pointer mapping, app behavior and Sparkle signatures…'
python3 scripts/check-crossing.py
swift test
tools=(.build/artifacts/*/Sparkle/bin/sign_update)
if [[ ${#tools[@]} -ne 1 || ! -x "${tools[0]}" ]]; then
    echo 'Expected one Sparkle sign_update executable from SwiftPM.' >&2
    exit 1
fi
python3 scripts/test-appcast.py --tool "${tools[0]}"

if $release; then
    echo "Rehearsing universal builds and packaging for ${commit}…"
    bash scripts/build-app.sh --universal
    bash scripts/build-app.sh --dev --universal
    bash scripts/test-install.sh --dev
    bash scripts/package-release.sh "v$(head -1 VERSION)"
    # Fork builds omit the public update key required by this test.
    if [[ ${GITHUB_REPOSITORY:-fangbinwei/ScreenBridge} == fangbinwei/ScreenBridge ]]; then
        python3 -I scripts/test-release-signing.py --directory dist/release
    fi
fi
echo 'Preflight passed. 本地预检通过。'
