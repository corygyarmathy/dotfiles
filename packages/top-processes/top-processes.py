"""Print the programs using the most memory and processor time, as JSON lines.

Processes are grouped by program and user, because a browser, or a program that
keeps starting itself, is many small processes. Memory includes what was
swapped out, where a leak ends up, and leaves out what processes share, which
would be counted once for each. Processor time is a percentage of the whole
machine, since the line before.

Every process is readable without being root.
"""

import json
import os
import pwd
import re
import time
from collections import defaultdict
from pathlib import Path

COUNT = 8
INTERVAL = 3
TICKS = os.sysconf("SC_CLK_TCK") * (os.cpu_count() or 1)

INTERPRETER = re.compile(r"(python|node|electron|bash|sh|perl|ruby|java)[\d.]*$")
# Parts of a path that do not say which program it belongs to.
GENERIC = re.compile(
    r"(app|app\.asar|resources|dist|lib|libexec|share|bin|src|(main|index|cli|server)\.\w+)$"
)


def clean(name: str) -> str:
    """Undo what Nix does to names: ".foo-wrapped", which the kernel may cut
    short, and the hash of a store path."""
    if name.startswith("."):
        name = re.sub(r"-(w(r(a(p(p(ed?)?)?)?)?)?)?$", "", name[1:])
    return re.sub(r"^[a-z0-9]{32}-", "", name)


def script_name(args: list[str]) -> str:
    """The program that an interpreter is running, or nothing."""
    if "-c" in args or "-e" in args:
        return ""
    script = next((a for a in args if a and not a.startswith("-")), "")
    parts = [p for p in script.split("/") if p and not GENERIC.match(p)]
    return clean(parts[-1]) if parts else ""


def read(pid: str) -> dict:
    root = Path("/proc", pid)
    status = dict(
        line.split(":", 1)
        for line in (root / "status").read_text(errors="replace").splitlines()
        if ":" in line
    )
    # The name is in brackets, and can itself hold spaces and brackets.
    stat = (root / "stat").read_text(errors="replace").rpartition(")")[2].split()
    args = (
        (root / "cmdline")
        .read_bytes()
        .decode(errors="replace")
        .rstrip("\0")
        .split("\0")
    )
    if len(args) == 1:
        # A program that rewrote its own title, such as "sshd: someone".
        args = args[0].split()

    def kilobytes(field: str) -> int:
        return int(status.get(field, "0").split()[0])

    return {
        "comm": status["Name"].strip(),
        "parent": stat[1],
        "ticks": int(stat[11]) + int(stat[12]),
        "started": stat[19],
        "uid": int(status["Uid"].split()[0]),
        "args": args,
        "memory": 1024 * sum(map(kilobytes, ("RssAnon", "VmSwap"))),
    }


def program(pid: str, processes: dict) -> str:
    process = processes[pid]
    if not process["args"]:
        return "kernel"
    name = clean(os.path.basename(process["args"][0]).rstrip(":").lstrip("-"))
    if not INTERPRETER.match(name):
        return name or process["comm"]
    script = script_name(process["args"][1:])
    if script:
        return script
    # Electron's helpers only name their type, so they count as their parent.
    parent = process["parent"]
    if name == "electron" and parent in processes and parent != pid:
        return program(parent, processes)
    return clean(process["comm"])


def snapshot() -> dict:
    processes = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            processes[pid] = read(pid)
        except (OSError, KeyError, IndexError):
            # It ended while being read.
            continue
    return processes


def user(uid: int) -> str:
    if uid == os.getuid():
        return ""
    try:
        return pwd.getpwuid(uid).pw_name
    except KeyError:
        return str(uid)


def report(before: dict, now: dict, seconds: float) -> dict:
    groups = defaultdict(lambda: {"count": 0, "memory": 0, "cpu": 0.0})
    for pid, process in now.items():
        old = before.get(pid)
        # Numbers are reused, so the start time has to match as well.
        same = old is not None and old["started"] == process["started"]
        group = groups[program(pid, now), process["uid"]]
        group["count"] += 1
        group["memory"] += process["memory"]
        group["cpu"] += (
            100 * (process["ticks"] - (old["ticks"] if same else 0)) / TICKS / seconds
        )
    rows = [
        {"name": name, "user": user(uid), **group}
        for (name, uid), group in groups.items()
    ]
    return {
        key: sorted(rows, key=lambda r: -r[key])[:COUNT] for key in ("memory", "cpu")
    }


def main() -> None:
    before, then = snapshot(), time.monotonic()
    # Soon, so that a panel has something to show.
    pause = 0.5
    while True:
        time.sleep(pause)
        now, at = snapshot(), time.monotonic()
        print(json.dumps(report(before, now, at - then)), flush=True)
        before, then, pause = now, at, INTERVAL


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
