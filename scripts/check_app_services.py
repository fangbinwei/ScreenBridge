"""Check the reviewed dependency before resolution and its checkout after building."""
import argparse
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import sys

IDENTITY = "swift-app-services"
SOURCE = "https://github.com/fangbinwei/swift-app-services.git"


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--scratch-path", type=Path, help="Also verify the resolved checkout")
    args = parser.parse_args()
    script = Path(__file__).absolute()
    checker = script.with_name("check_lock.py")
    path = script.parents[1] / "Package.resolved"
    approval = script.with_name("app_services.json")
    if any(not item.is_file() or item.resolve() != item for item in (script, checker, path, approval)):
        raise ValueError("expected local dependency checkers and lock")
    adapter = script.parents[1] / "Sources/ScreenBridge/SparkleUpdateCycle.swift"
    # Reject the former bundled source and the published one even if renamed.
    copies = {
        "9919e4e20cd39e21faa0bac97e12a5cd656d2fb76509dbd78f78a0cc42807838",
        "ab424f4e3dd32ba287b495c80a341f227c9f3f35222b3cb7391a22eb42abdb04",
    }
    sources = script.parents[1] / "Sources"
    # The isolated packaging test stages only the dependency records and scripts.
    pending = [sources] if sources.exists() or sources.is_symlink() else []
    while pending:
        item = pending.pop()
        if item.is_symlink():
            raise ValueError("unexpected Sparkle adapter copy or linked source: " + str(item))
        if item.is_dir():
            pending.extend(item.iterdir())
        elif item.suffix.casefold() == ".swift" and (
                not item.is_file() or item.name.casefold() == adapter.name.casefold()
                or hashlib.sha256(item.read_bytes()).hexdigest() in copies):
            raise ValueError("unexpected Sparkle adapter copy: " + str(item))
    sparkle = script.with_name("app_sparkle.json")
    if not sparkle.is_file() or sparkle.resolve() != sparkle:
        raise ValueError("missing Sparkle review")
    inputs = (path, approval, sparkle)
    snapshot = {item: item.read_bytes() for item in inputs}
    check = runpy.run_path(str(checker))["check"]
    for identity, url, record in ((IDENTITY, SOURCE, approval),
                                  ("swift-app-services-sparkle", "https://github.com/fangbinwei/swift-app-services-sparkle.git", sparkle)):
        data = json.loads(snapshot[record])
        if not isinstance(data, dict) or data.get("url") != url:
            raise ValueError("unexpected source for " + identity)
        check(path, identity, approval=record, scratch=args.scratch_path)
    if any(item.resolve() != item or item.read_bytes() != snapshot[item] for item in inputs):
        raise ValueError("lock or review changed during validation")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Package.resolved: {error}")
