#!/usr/bin/env python3
"""Print what changed between two builds of a host, ignoring what always does.

    closure-changes.py <before> <after> <revision>

<before> and <after> are files listing each build's closure, one store path per
line (`nix path-info -r`); <revision> is the commit both were built from.
Prints one line per changed store path, or nothing.

Store paths cannot be compared directly. The build at the updated lock comes
from a modified checkout, so its recorded revision differs, and with it the
hash of everything that refers to it. So this compares the files inside the
paths that differ, with hashes and revisions blanked out. The hash of a path in
both closures is kept: that path did not change, so referring to it instead of
another of the same name is a change.

Anything not listed here as noise counts as a change. A wrong "changed" costs a
pull request; a wrong "unchanged" keeps an update from the hosts.
"""

import os
import re
import sys
from collections import defaultdict

HASH = re.compile(rb"/nix/store/([0-9a-z]{32})-")
# Documentation, and fontconfig caches, which are named after store paths.
NOISE = re.compile(
    r"(^|/)share/(man|doc|info)(/|$)|(^|/)[0-9a-f]{32}-[^/]+\.cache-[0-9]+$"
)
MAX_LINES = 40


def is_ignored_source(path):
    """Nixpkgs' source, carried for the flake registry, or this repository's.

    Both builds come from one commit, so this repository's source differs only
    by the lock and the package hashes refreshed against it.
    """
    return any(
        os.path.exists(f"{path}/{marker}")
        for marker in (
            "pkgs/top-level/all-packages.nix",
            ".github/workflows/closure-changes.py",
        )
    )


class Closure:
    def __init__(self, listing, revision):
        with open(listing) as lines:
            self.paths = set(lines.read().split())
        if not self.paths:
            sys.exit(f"{listing} lists no store paths")
        self.shared = set()  # Hashes of the paths in both closures.

        noise = [re.escape(revision) + "(-dirty)?"]
        # A system is named nixos-system-<host>-<release>.<date>.<revision>,
        # after the nixpkgs it was built from.
        label = re.compile(r"-nixos-system-.*-(\d\d\.\d\d\.\d{8}\.([0-9a-f]{7,}))$")
        for match in filter(None, map(label.search, self.paths)):
            noise += [re.escape(match[1]), match[2] + "[0-9a-f]*"]
        self.revisions = re.compile("|".join(noise).encode())

    def blank(self, data):
        def blank_hash(match):
            return match[0] if match[1] in self.shared else b"/nix/store/HASH-"

        return self.revisions.sub(b"REVISION", HASH.sub(blank_hash, data))

    def by_name(self, paths):
        names = defaultdict(list)
        for path in sorted(paths):
            name = os.path.basename(path)[33:]
            names[self.blank(name.encode()).decode()].append(path)
        return names

    def files(self, root):
        """Every file under a store path, by relative name, with its content."""
        found = {}

        def visit(path, name):
            if NOISE.search(name):
                return
            if os.path.islink(path):
                found[name] = ("link", self.blank(os.fsencode(os.readlink(path))))
            elif os.path.isdir(path):
                entries = os.listdir(path)
                if not entries:
                    found[name] = ("directory", b"")
                for entry in entries:
                    visit(f"{path}/{entry}", f"{name}/{entry}" if name else entry)
            else:
                with open(path, "rb") as file:
                    kind = "program" if os.access(path, os.X_OK) else "file"
                    found[name] = (kind, self.blank(file.read()))

        visit(root, "")
        return found


def changes(before, after):
    shared = {os.path.basename(p)[:32].encode() for p in before.paths & after.paths}
    before.shared = after.shared = shared
    old = before.by_name(before.paths - after.paths)
    new = after.by_name(after.paths - before.paths)

    for name in sorted(old.keys() | new.keys()):
        was = [before.files(p) for p in old[name] if not is_ignored_source(p)]
        now = [after.files(p) for p in new[name] if not is_ignored_source(p)]
        # Several paths can share a name, so set aside the ones that match.
        for files in list(was):
            if files in now:
                was.remove(files)
                now.remove(files)

        for index in range(max(len(was), len(now))):
            if index >= len(was):
                yield f"{name}: added"
            elif index >= len(now):
                yield f"{name}: removed"
            else:
                a, b = was[index], now[index]
                differ = sorted(f for f in a.keys() | b.keys() if a.get(f) != b.get(f))
                shown = ", ".join(f for f in differ[:3] if f)
                more = f" and {len(differ) - 3} more" if len(differ) > 3 else ""
                yield f"{name}: changed" + (f" ({shown}{more})" if shown else "")


def main():
    before, after, revision = sys.argv[1:]
    for count, line in enumerate(
        changes(Closure(before, revision), Closure(after, revision))
    ):
        if count == MAX_LINES:
            print("(more not listed)")
            break
        print(line)


if __name__ == "__main__":
    main()
