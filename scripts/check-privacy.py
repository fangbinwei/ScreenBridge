#!/usr/bin/env python3
"""Check the Git index for accidental disclosure without printing matched data."""

import os
import re
import subprocess
import sys
from pathlib import Path


CHECKS = {
    "raw display data": re.compile(rb"\x00\xff{6}\x00|00(?:ff){6}00[0-9a-f]{240}", re.I),
    "personal path": re.compile(rb"/(?:Users|home)/[\w.-]+/|/var/folders/[\w-]+/[\w-]+/"),
    "private project link": re.compile(
        rb"https?://(?:claude\.ai/(?:code/artifact|chat|share|project)|chatgpt\.com/(?:c|share))/[\w-]+", re.I
    ),
    "private key": re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----"),
}


def main():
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
        data = subprocess.check_output(["git", "cat-file", "blob", oid], cwd=root)
        for label, pattern in CHECKS.items():
            match = pattern.search(data)
            if match:
                line = data.count(b"\n", 0, match.start()) + 1
                print(f"{os.fsdecode(name)!r}:{line}: possible {label}", file=sys.stderr)
                failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
