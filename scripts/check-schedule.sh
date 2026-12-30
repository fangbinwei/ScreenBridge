#!/bin/bash
# Works from a source archive without Git or a sibling checkout.
set -euo pipefail
unset CDPATH GLOBIGNORE
cd "$(dirname "$0")/.."

schedule=Sources/UpdatePolicy/UpdateSchedule.swift
if [[ -L Sources || -L Sources/UpdatePolicy || -L $schedule || ! -f $schedule ]]; then
    echo 'Expected a local UpdateSchedule source file.' >&2
    exit 1
fi
shopt -s dotglob nullglob
for file in Sources/UpdatePolicy/*; do
    [[ $file == "$schedule" ]] && continue
    [[ $file == Sources/UpdatePolicy/.DS_Store && ! -L $file && -f $file ]] && continue
    echo 'Expected only UpdateSchedule.swift in Sources/UpdatePolicy.' >&2
    exit 1
done
printf '%s  %s\n' '7eb7a40eb00dd0f8092746e1b5e8931c7fe9dc81f6d60979582096c31b93d668' "$schedule" | shasum -a 256 -c -
