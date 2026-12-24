#!/usr/bin/env python3
"""Print which modifier keys are held, one line for each change.

A line is the held modifiers in a fixed order, such as "super shift", or "none".
Wayland does not show a client the keys sent to other windows, so this reads
evdev, which needs membership of the input group.

Follows a ZSA keyboard (Voyager, Moonlander, ErgoDox EZ) if there is one, and
otherwise any keyboard with standard modifier keycodes. Reconnects when the
device goes away.
"""

import time

import evdev
from evdev import ecodes

# --- Configuration -----------------------------------------------------------

# The order they are printed in
MOD_ORDER = ["super", "alt", "ctrl", "shift"]

# Map evdev keycodes → canonical modifier name
MOD_KEYS = {
    ecodes.KEY_LEFTSHIFT: "shift",
    ecodes.KEY_RIGHTSHIFT: "shift",
    ecodes.KEY_LEFTCTRL: "ctrl",
    ecodes.KEY_RIGHTCTRL: "ctrl",
    ecodes.KEY_LEFTALT: "alt",
    ecodes.KEY_RIGHTALT: "alt",
    ecodes.KEY_LEFTMETA: "super",
    ecodes.KEY_RIGHTMETA: "super",
}

# Keywords to identify ZSA keyboards in evdev device names
ZSA_KEYWORDS = ["zsa", "voyager", "moonlander", "ergodox"]

RETRY_INTERVAL = 2  # seconds between device scans when disconnected


# --- Functions ---------------------------------------------------------------

# Suffixes used by secondary ZSA evdev interfaces that advertise key
# capabilities but don't actually carry keystroke events.
ZSA_SECONDARY_SUFFIXES = ["keyboard", "consumer control", "system control"]


def find_keyboard():
    """Find the best keyboard evdev device to monitor.

    ZSA keyboards expose multiple evdev nodes. The one that actually
    carries keystroke events is the *base* device whose name is just
    the product name (e.g. "ZSA Technology Labs Voyager") without a
    suffix like "Keyboard", "Consumer Control", or "System Control".
    The suffixed "Keyboard" node advertises the same capabilities but
    produces no events — so we must prefer the base name.

    Falls back to any device with modifier key capabilities if no ZSA
    device is found.
    """
    zsa_primary = []
    zsa_secondary = []
    other_candidates = []

    for path in evdev.list_devices():
        try:
            device = evdev.InputDevice(path)
        except (OSError, PermissionError):
            continue

        caps = device.capabilities()
        if ecodes.EV_KEY not in caps:
            continue

        keys = caps[ecodes.EV_KEY]
        if ecodes.KEY_LEFTSHIFT not in keys:
            continue

        name_lower = device.name.lower()
        if any(kw in name_lower for kw in ZSA_KEYWORDS):
            # Check if this is a secondary interface (has a suffix
            # beyond the base product name)
            is_secondary = any(
                name_lower.endswith(suffix) for suffix in ZSA_SECONDARY_SUFFIXES
            )
            if is_secondary:
                zsa_secondary.append(device)
            else:
                zsa_primary.append(device)
        else:
            other_candidates.append(device)

    candidates = zsa_primary or zsa_secondary or other_candidates
    return candidates[0] if candidates else None


def emit(active_mods):
    """Print the held modifiers as one line."""
    held = [mod for mod in MOD_ORDER if mod in active_mods]
    print(" ".join(held) or "none", flush=True)


def monitor(device):
    """Read evdev events and emit state changes."""
    active = set()
    emit(active)

    for event in device.read_loop():
        if event.type != ecodes.EV_KEY or event.code not in MOD_KEYS:
            continue

        mod = MOD_KEYS[event.code]
        prev = frozenset(active)

        if event.value > 0:  # 1 = press, 2 = held repeat
            active.add(mod)
        else:  # 0 = release
            active.discard(mod)

        if frozenset(active) != prev:
            emit(active)


def main():
    """Entry point — scan, monitor, and reconnect on failure."""
    # Something to show before the first key is pressed
    emit(set())

    while True:
        keyboard = find_keyboard()
        if keyboard is not None:
            try:
                monitor(keyboard)
            except OSError:
                # Device disconnected mid-read — will retry
                emit(set())
        time.sleep(RETRY_INTERVAL)


if __name__ == "__main__":
    main()
