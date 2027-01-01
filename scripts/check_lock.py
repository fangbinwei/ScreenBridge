"""Verify one direct SwiftPM dependency before or after frozen resolution."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate JSON key")
    return result


def read_file(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("expected a regular file: " + path.name)
    return path.read_bytes()


def release(value):
    if not isinstance(value, str) or not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", value):
        raise ValueError("expected a stable major.minor.patch release")
    return tuple(map(int, value.split(".")))


def check_requirement(requirement, version, reviewed):
    if reviewed:
        selected = release(version)
    if requirement == {"exact": [version]}:
        return
    if not reviewed or not isinstance(requirement, dict) or set(requirement) != {"range"}:
        raise ValueError("expected an exact version or an approved minor range")
    interval, = requirement["range"]
    if not isinstance(interval, dict) or set(interval) != {"lowerBound", "upperBound"}:
        raise ValueError("invalid version range")
    lower = release(interval["lowerBound"])
    upper = release(interval["upperBound"])
    if upper != (lower[0], lower[1] + 1, 0) or not lower <= selected < upper:
        raise ValueError("expected a single minor range containing the reviewed version")


def check_checkout(scratch, identity, state):
    # Only inspect the checkout used by this build. No fetches or parent-repo lookup.
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", identity):
        raise ValueError("invalid checkout identity")
    checkout = scratch / "checkouts" / identity
    if any(p.is_symlink() or not p.is_dir() for p in
           (scratch, checkout.parent, checkout, checkout / ".git")):
        raise ValueError("missing or linked SwiftPM checkout")
    env = dict(PATH=os.defpath, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_NO_LAZY_FETCH="1", GIT_ALLOW_PROTOCOL="", GIT_OPTIONAL_LOCKS="0")
    command = ["git", "--no-replace-objects", "--git-dir=.git", "--work-tree=.",
               "rev-parse", "--verify", "--quiet"]
    try:
        for ref in ("refs/tags/" + state["version"], "HEAD"):
            revision = subprocess.check_output([*command, ref + "^{commit}"],
                                               cwd=checkout, env=env, text=True).strip()
            if revision != state["revision"]:
                raise ValueError("release tag or checkout differs from reviewed revision")
    except subprocess.CalledProcessError as error:
        raise ValueError("cannot verify checkout and release tag") from error


def check(path, identity, *, approval=None, scratch=None):
    original = read_file(path)
    if scratch is not None and approval is None:
        raise ValueError("checkout verification requires a review record")
    record = read_file(approval) if approval is not None else None
    try:
        lock = json.loads(original, object_pairs_hook=unique)
        if type(lock["version"]) is not int or lock["version"] not in (2, 3):
            raise ValueError("unsupported lock format")
        pin, = [row for row in lock["pins"] if row["identity"] == identity]
        state = pin["state"]
        if (pin["kind"] != "remoteSourceControl" or set(state) != {"revision", "version"}
                or not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", state["revision"])
                or not isinstance(state["version"], str) or not state["version"]
                or not isinstance(pin["location"], str) or not pin["location"]):
            raise ValueError("expected a versioned Git pin")
        if record is not None:
            approved = json.loads(record, object_pairs_hook=unique)
            if approved != dict(identity=identity, url=pin["location"], **state):
                raise ValueError("lock differs from reviewed source, version or revision")

        # Evaluates only a trusted local manifest. Does not resolve dependencies.
        manifest = json.loads(subprocess.check_output(
            ["swift", "package", "dump-package"], cwd=path.parent), object_pairs_hook=unique)
        dependency, = [source for entry in manifest["dependencies"]
                       for source in entry.get("sourceControl", []) if source["identity"] == identity]
        remote, = dependency["location"]["remote"]
        if pin["location"] != remote["urlString"]:
            raise ValueError("source differs from the manifest")
        check_requirement(dependency["requirement"], state["version"], record is not None)
        if scratch is not None:
            check_checkout(scratch, identity, state)
    except (KeyError, TypeError, AttributeError, ValueError) as error:
        raise ValueError(f"invalid or missing pin for {identity} ({error})") from error
    if read_file(path) != original or (approval is not None and read_file(approval) != record):
        raise ValueError("lock or review record changed during validation")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("identity")
    parser.add_argument("--approval", type=Path, help="Independent reviewed JSON record")
    parser.add_argument("--scratch-path", type=Path, help="After resolution, check Git tag and HEAD here")
    args = parser.parse_args()
    try:
        check(Path.cwd() / "Package.resolved", args.identity, approval=args.approval, scratch=args.scratch_path)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Package.resolved: {error}")
