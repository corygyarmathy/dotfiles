#!/usr/bin/env python3
"""Render binds.lua as the keybind sheet rofi-menu presents.

binds.lua defines around sixty
bindings across labelled sections, and the only way to see them used to be
opening the file. This parses the deployed copy and renders every hl.bind(...)
call, grouped by the section comments the file already has.

The parse is deliberately narrow - it understands this file's one style, not
Lua. It is written by one person in one style and the form is stable; if it
ever stops parsing, the failure is a sheet that does not open, not a system
failure. The build also runs this over the checked-in binds.lua (see
hyprland.nix) so the sheet cannot silently stop opening at runtime.

Usage: keybind-sheet.py [--json] [file...]   (defaults to binds.lua and
shell-binds.lua in ~/.config/hypr)
Prints the sheet - section headers and one entry per line - for rofi-menu, or
with --json one object per bind, for Quickshell.
"""

import json
import os
import re
import sys

# A token in a key expression: a string literal, or a bare word (a variable
# or a name). Literals carry the separators, so they are concatenated raw.
TOKEN = re.compile(r'"(?:[^"\\]|\\.)*"|[A-Za-z_][A-Za-z0-9_]*')

# Section headers are "-- Title" lines between two "----" fences. A prose
# comment has a fence above it at most, which keeps it out of the sheet.
FENCE = re.compile(r"^--[\s-]+$")
HEADER = re.compile(r"^--\s+[A-Z]")
NOT_HEADER = re.compile(r"https?://|[.:/]$")


# Keys whose name is not what is printed on them.
KEY_NAMES = {
    "bracketleft": "[",
    "bracketright": "]",
    "slash": "/",
    "grave": "`",
    "mouse:272": "Left click",
    "mouse:273": "Right click",
}


def key_name(name):
    if name in KEY_NAMES:
        return KEY_NAMES[name]
    # SUPER and escape, but not XF86AudioPlay or 1-10.
    return name.capitalize() if name.isupper() or name.islower() else name


def render_key(expr):
    """Expand a bind's key expression the way the file uses it.

    `mod` is the SUPER variable the file defines; the workspace-loop binds
    concatenate a `key` variable that iterates 1-10. Everything else is a
    literal, or a name this parser does not understand and marks as such.
    """
    out = ""
    for token in TOKEN.findall(expr):
        if token.startswith('"'):
            out += token[1:-1]
        elif token == "mod":
            out += "SUPER"
        elif token == "key":
            out += "1-10"
        else:
            out += "<%s>" % token
    return " + ".join(key_name(name) for name in out.strip().split(" + "))


def describe(action):
    """A label for the bind's action: its description, or else a guess.

    An exec_cmd string is the command itself; a dispatcher call is its method
    name (window.close, focus); anything else is shown as written.
    """
    match = re.search(r'\bdescription = "((?:[^"\\]|\\.)*)"', action)
    if match:
        return match.group(1)
    match = re.search(r'exec_cmd\("((?:[^"\\]|\\.)*)"\)', action)
    if match:
        return match.group(1)
    match = re.search(r"hl\.dsp\.([A-Za-z0-9_.]+)\(", action)
    if match:
        return match.group(1)
    return action


def parse(path):
    """Yield (section, key, action) for every bind, in file order."""
    section = "Keybinds"
    in_submap = False
    prev_was_fence = False
    title = ""
    buf = ""
    depth = 0

    with open(path) as handle:
        for raw in handle:
            line = raw.rstrip("\n").strip()

            if line.startswith("--"):
                if FENCE.match(line):
                    # The fence below a title is what makes it one.
                    section = title or section
                    title = ""
                    prev_was_fence = True
                else:
                    text = line[2:].strip()
                    is_title = prev_was_fence and HEADER.match(line)
                    title = text if is_title and not NOT_HEADER.search(line) else ""
                    prev_was_fence = False
                continue
            title = ""
            prev_was_fence = False

            if "define_submap" in line:
                in_submap = True
                continue
            if in_submap:
                if line == "end)":
                    in_submap = False
                continue

            if "hl.bind(" in line:
                if buf == "":
                    buf = line
                    depth = line.count("(") - line.count(")")
                else:
                    buf += " " + line
                    depth += line.count("(") - line.count(")")
            elif buf != "":
                # A continuation line of a multi-line bind - an argument line
                # does not itself contain "hl.bind(".
                buf += " " + line
                depth += line.count("(") - line.count(")")
            else:
                continue

            if depth <= 0:
                args = buf[len("hl.bind(") :].rstrip()
                if args.endswith(")"):
                    args = args[:-1]
                key_expr, _, rest = args.partition(",")
                yield section, render_key(key_expr), describe(rest)
                buf = ""
                depth = 0


def main(argv):
    as_json = "--json" in argv
    files = [arg for arg in argv[1:] if arg != "--json"]
    hypr = os.path.expanduser("~/.config/hypr")
    paths = files or [
        os.path.join(hypr, name) for name in ("binds.lua", "shell-binds.lua")
    ]
    try:
        rows = [row for path in paths for row in parse(path)]
    except OSError as exc:
        print("keybind-sheet: %s" % exc, file=sys.stderr)
        return 1

    if as_json:
        for section, key, action in rows:
            print(json.dumps({"section": section, "key": key, "action": action}))
        return 0

    current = None
    for section, key, action in rows:
        if section != current:
            current = section
            print("── %s ──" % section)
        print("%s  %s" % (key.ljust(18), action))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
