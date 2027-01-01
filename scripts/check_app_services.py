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
    if (not adapter.is_file() or adapter.resolve() != adapter
            or hashlib.sha256(adapter.read_bytes()).hexdigest() != "9919e4e20cd39e21faa0bac97e12a5cd656d2fb76509dbd78f78a0cc42807838"):
        raise ValueError("unexpected Sparkle adapter")
    original = path.read_bytes()
    review = approval.read_bytes()
    if not isinstance(record := json.loads(review), dict) or record.get("url") != SOURCE:
        raise ValueError("unexpected Swift App Services source")
    runpy.run_path(str(checker))["check"](path, IDENTITY, approval=approval, scratch=args.scratch_path)
    if approval.read_bytes() != review:
        raise ValueError("approval changed during validation")
    if original != path.read_bytes():
        raise ValueError("lock changed during validation")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Package.resolved: {error}")
