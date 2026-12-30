"""Check one exact SwiftPM source dependency before building with frozen resolution."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys


def check(path, identity):
    if path.is_symlink() or not path.is_file():
        raise ValueError("expected a regular lock file in the checkout")
    try:
        lock = json.loads(path.read_bytes())
        if lock["version"] not in (2, 3):
            raise ValueError("unsupported lock format")
        pin, = [row for row in lock["pins"] if row["identity"] == identity]
        state = pin["state"]
        if pin["kind"] != "remoteSourceControl" or not re.fullmatch(
                r"[0-9a-f]{40}|[0-9a-f]{64}", state["revision"]):
            raise ValueError("expected a Git revision")

        # Read the local manifest without resolving or fetching dependencies.
        manifest = json.loads(subprocess.check_output(
            ["swift", "package", "dump-package"], cwd=path.parent))
        dependency, = [source for entry in manifest["dependencies"]
                       for source in entry.get("sourceControl", []) if source["identity"] == identity]
        remote, = dependency["location"]["remote"]
        version, = dependency["requirement"]["exact"]
        if pin["location"] != remote["urlString"] or state["version"] != version:
            raise ValueError("source or version differs from the manifest")
    except (KeyError, TypeError, AttributeError, ValueError) as error:
        raise ValueError(f"invalid or missing exact pin for {identity} ({error})") from error


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("identity")
    args = parser.parse_args()
    try:
        check(Path.cwd() / "Package.resolved", args.identity)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Package.resolved: {error}")
