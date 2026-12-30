"""Consumer guard for the approved update library. Review these values together on upgrade."""
import json
from pathlib import Path
import runpy
import subprocess
import sys

IDENTITY = "swift-app-services"
SOURCE = "https://github.com/fangbinwei/swift-app-services.git"
APPROVED = {"version": "0.1.0", "revision": "ca0bb65c793a043d1c877dc8694145ae8bdb1bc1"}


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
