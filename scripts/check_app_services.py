"""Consumer guard for the approved update library. Review these values together on upgrade."""
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import sys

IDENTITY = "swift-app-services"
SOURCE = "https://github.com/fangbinwei/swift-app-services.git"
APPROVED = {"version": "0.4.0", "revision": "1faf889859e085da99e3bdc1395a4e495f33ffe0"}


def unique(fields):
    result = dict(fields)
    if len(result) != len(fields):
        raise ValueError("duplicate JSON key")
    return result


def check_pin(data):
    try:
        lock = json.loads(data, object_pairs_hook=unique)
        pin, = [item for item in lock["pins"] if item["identity"] == IDENTITY]
        if (pin["kind"] != "remoteSourceControl" or pin["location"] != SOURCE or pin["state"] != APPROVED):
            raise ValueError("unapproved source or version")
    except (KeyError, ValueError, TypeError) as error:
        raise ValueError("expected the reviewed Swift App Services release") from error


def main():
    script = Path(__file__).absolute()
    checker = script.with_name("check_lock.py")
    path = script.parents[1] / "Package.resolved"
    if any(not item.is_file() or item.resolve() != item for item in (script, checker, path)):
        raise ValueError("expected local dependency checkers and lock")
    adapter = script.parents[1] / "Sources/ScreenBridge/SparkleUpdateCycle.swift"
    if (not adapter.is_file() or adapter.resolve() != adapter
            or hashlib.sha256(adapter.read_bytes()).hexdigest() != "9919e4e20cd39e21faa0bac97e12a5cd656d2fb76509dbd78f78a0cc42807838"):
        raise ValueError("unexpected Sparkle adapter")
    original = path.read_bytes()
    check_pin(original)
    runpy.run_path(str(checker))["check"](path, IDENTITY)
    if original != path.read_bytes():
        raise ValueError("lock changed during validation")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Package.resolved: {error}")
