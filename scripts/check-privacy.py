#!/usr/bin/env python3
"""Check the Git index and optional release executable for accidental disclosure without printing matched data."""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path


CHECKS = {
    # The parser embeds the 8-byte header by itself. Real EDIDs follow it with a vendor ID.
    "raw display data": re.compile(rb"\x00\xff{6}\x00(?!\x00\x00).{120}|00(?:ff){6}00[0-9a-f]{240}", re.I | re.S),
    "personal path": re.compile(rb"/(?:Users|home)/[^/\x00\r\n]+/|/var/folders/[\w-]+/[\w-]+/"),
    "private project link": re.compile(
        rb"https?://(?:claude\.ai/(?:code/artifact|chat|share|project)|chatgpt\.com/(?:c|share))/[\w-]+", re.I
    ),
    "private key": re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----"),
}


def check(name, data):
    failed = False
    for label, pattern in CHECKS.items():
        match = pattern.search(data)
        if match:
            line = data.count(b"\n", 0, match.start()) + 1
            print(f"{name!r}:{line}: possible {label}", file=sys.stderr)
            failed = True
    return failed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--executable", type=Path, help="also check the packaged executable")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    files = subprocess.check_output(["git", "ls-files", "--stage", "-z"], cwd=root)
    failed = False
    for entry in files.split(b"\0"):
        if not entry:
            continue
        metadata, name = entry.split(b"\t", 1)
        mode, oid, stage = metadata.split()
        if mode == b"160000":  # A submodule points to a commit in another repository.
            continue
        if stage != b"0":
            sys.exit("Resolve merge conflicts before checking the index.")
        if name.lower().endswith((b'.p12', b'.pfx', b'.key', b'.keychain', b'.keychain-db')):
            print(f"{os.fsdecode(name)!r}: signing material must not be tracked", file=sys.stderr)
            failed = True
        data = subprocess.check_output(["git", "cat-file", "blob", oid], cwd=root)
        failed |= check(os.fsdecode(name), data)
    if args.executable:
        failed |= check(args.executable.name, args.executable.read_bytes())
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
