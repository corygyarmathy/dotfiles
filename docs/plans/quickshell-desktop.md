# Plan: the desktop in Quickshell

Replace waybar, rofi, dunst and swayosd with a single Quickshell shell built around a vertical bar, and move the lock screen to Quickshell with hyprlock as its fallback. External facts come from [the Quickshell shell survey](../research/quickshell-shell-survey.md). The visual design was settled on a clickable mockup, and the result is stated here in full. Progress lives in the issues and PRs this plan produces.

## Why

The desktop works, but it is several tools themed and checked separately, plus rofi scripts over `nmcli`, `bluetoothctl` and `wpctl`. Consistency is held together by generated colour files and a build gate per tool.

Quickshell has native services for most of what the scripts do, so they are replaced rather than ported. One surface also makes consistency structural: one theme file that everything reads, instead of copies checked against each other.

The cost is a bespoke shell on a pre-1.0 framework. See _Risks_.

## Rules

[ADR 0012](../adr/0012-the-desktop-is-held-to-six-rules.md) applies to every surface. On top of it:

- **Show what is true now.** Active states and problems are visible on the bar without interaction. Normal readings are one step away. Nothing is hidden merely to look tidy.
- **Scope test.** A feature goes in only if it needs the shell core, extends something that exists, fits the existing stack, and has someone to maintain it in a year. "Another shell has it" is not a reason.
- **Ownership.** Quickshell owns every surface outside an application. Hyprland owns window geometry, hypridle owns idle timing and logind events, and `lib/kanagawa-wave.nix` owns colour.
- **Keyboard and pointer both.** Every panel has a keybind and a click target. Hyprland signals the shell directly through its global shortcuts, because starting `qs ipc` for each key press takes longer than showing the result.
- **No motion.** No `Behavior` or animation blocks. Only a change the system makes on its own schedule may be gradual.
- **Nothing takes focus uninvited.** Popups, the OSD and the modifier indicator never take focus or input.

## Design

### Foundations

**One process.** Every surface except the lock screen lives in one config under `configs/quickshell/`, deployed through home-manager's `programs.quickshell` as a systemd user service.

**Theme.** A `Theme.qml` singleton holds the palette, geometry and type sizes. It is generated at build time from `lib/kanagawa-wave.nix` and `lib/geometry.nix`, and nothing else names a colour or a length. Text meant to be read uses `fg-secondary` or brighter; `fg-muted` is only for inactive icons, because it reaches about 2.9:1 on a tile. Type is never smaller than 11px, and detail text is 12px. Icons are Nerd Font glyphs.

**The toggle.** `cg.home.desktop.shell` is an enum, `"classic"` or `"quickshell"`, defaulting to `"classic"` until the switch. It sets the existing enable of each tool with `mkDefault`, turning a classic tool off only once the shell replaces it, so the desktop is complete after every step. The host's own explicit enables for those tools are removed, because they would override the toggle. It also asserts that exactly one notification daemon is enabled. `binds.lua` loads a small `shell-binds.lua` chosen by the toggle, holding only the binds that differ, and the binds-commands gate reads that file too.

### The bar

Vertical, 40px, on the left edge of every output. Groups are separated by gaps. Navigation and attention sit at the top, state and system at the bottom, and the empty space falls between them.

- _Navigation:_ the workspaces on that output as digits.
- _Attention, empty when all is well:_ failed units, a pending upgrade, and CPU, memory, disk or temperature only past a threshold, with the number. Memory counts only once swap is filling up too, because until then swap absorbs it.
- _State, only while true:_ held modifiers, media, microphone or screen in use, then active modes (night light, muted microphone), then the tray. Clicking a mode's icon turns it off, and clicking a tray icon opens its menu. Hex is left out of _microphone in use_, because it keeps the microphone open while idle.
- _Switches:_ do not disturb and stay awake. They are always there, so one click turns them on or off, and they change shape and colour when on, because a forgotten do not disturb costs a day of notifications.
- _System:_ system, display, network, bluetooth, audio, battery with its percentage, clock, power. The clock is `HH` over `MM`, with the weekday and day number beneath.

The system icon is permanent. It is the way into the system panel, not a reading, and its appearance does not change; problems appear in the attention group. Tooltips name an icon, its state and its keybind. Telemetry numbers live only in the system panel.

**Held modifiers** are a two-by-two grid, `M A` over `C S`, shown at the top of the state group while any modifier is held. Each key keeps its own position and colour, so it can be recognised by either. The empty space above absorbs the grid, so no other icon moves. Wayland gives a client no view of keys sent to other windows, so the existing evdev reader stays as a small helper, emitting state instead of waybar markup.

**When the bar runs out of height,** the tray folds into one icon. The other groups are never dropped.

### Panels

Panels are fused to the bar at the height of the icon that opened them, with the standard border on the three free sides and none on the seam. A panel grows away from the nearer screen edge. One is open at a time, and Escape or a click outside closes it.

| Panel                      | Opened from                           | Keybind         |
| -------------------------- | ------------------------------------- | --------------- |
| Network                    | the network icon                      | `Super+Shift+W` |
| Bluetooth                  | the bluetooth icon                    | `Super+Shift+B` |
| Audio                      | the audio icon                        | `Super+Shift+A` |
| Battery                    | the battery icon                      | `Super+Shift+E` |
| Display                    | the display icon                      | `Super+Shift+S` |
| System                     | the system icon or any attention icon | `Super+I`       |
| Calendar and notifications | the clock                             | `Super+M`       |
| Session                    | the power icon                        | `Super+Escape`  |

**One panel per subject.** The bar has an icon for each subject, so each icon opens only that subject, with its list already in view. A combined quick settings panel was built first and dropped: it put the list that was asked for in the middle of settings that were not.

- **Network:** the Wi-Fi switch and the networks.
- **Bluetooth:** its switch, the paired devices, and a way to pair another.
- **Audio:** volume and outputs, then the microphone switch and inputs, then the mixer.
- **Battery:** charge and time left, then the power profile.
- **Display:** the brightness of each display, and night light.

**System** shows failed units with their journal, upgrade status, telemetry with thresholds marked, and the programs using the most. **Calendar and notifications** shows a month, a do-not-disturb toggle and the notification history. A popup that goes away stays in the history with its actions working, and a dot on the clock marks anything not yet looked at, so that do not disturb never loses a notification. **Session** offers lock, log out, suspend, reboot and power off, without a confirmation dialog, because opening the panel was the first deliberate step.

Notification popups appear top-right, away from the bar. The OSD appears beside the audio icon for both volume and brightness, takes no input and disappears after a timeout.

### The launcher

Centred. By default it searches apps and evaluates arithmetic; a prefix switches the mode.

| Prefix | Mode                      | Keybind         |
| ------ | ------------------------- | --------------- |
| none   | apps and arithmetic       | `Super+R`       |
| `#`    | open windows              | `Super+W`       |
| `;`    | clipboard history         | `Super+Shift+V` |
| `@`    | projects                  | `Super+P`       |
| `?`    | the keybind sheet         | `Super+/`       |
| `>`    | session and shell actions |                 |
| `/`    | lists the prefixes        |                 |

The window is kept while hidden, and its rows are reused, because making them takes longer than showing them. Nested choices rewrite the query and keep the launcher open. Applications and projects that are chosen most come first, and open windows are listed with the previous one first, so that `Super+W` and Enter goes back to it. Applications start through Hyprland, so that they do not belong to the shell and close when it restarts. There is no dmenu-style entry point, because no script needs one: the screenshot tool asked its one question through rofi, and a button on its notification replaces that.

### Lock, idle and night light

The lock screen is Quickshell's `WlSessionLock` with its PAM service, running as its own `qs` instance and unit, so a crash in the bar cannot take the lock down. It is started to lock and ends when unlocked, so its unit running means the session is locked, and there is no old copy waiting after a rebuild. Three layers cover the lock itself dying:

- Hyprland's `misc:allow_session_lock_restore = true`, so a restarted locker is accepted. Hyprland would show the windows for a moment while that happens, so the lock sets `misc:lockdead_screen_delay` to 0 first.
- A lock that crashed or was killed is started again. systemd counts a lock as started only once Hyprland reports the session as secure.
- A lock that keeps crashing, does not lock in time or cannot check passwords is replaced by hyprlock, also while the session is locked.

hypridle stays, because Quickshell's `IdleMonitor` cannot see logind's sleep and lock signals. Night light stays on hyprsunset, controlled from its tile.

### One gate

A VM test starts a headless sway and runs `qs` against the deployed config. It passes only if `Configuration Loaded` appears with no `WARN scene`, `ReferenceError` or `TypeError` line before the timeout. A shell that does not load leaves no bar, no notifications and no launcher. The lock screen has a VM test of its own, because its failure locks the user out. No other gate is added until a real silent failure earns one.

## Sequence

1. **Spikes.** Each is short and settles one detail above: native networking, hyprsunset control, lock recovery, sharing the theme between two instances, and power profiles through `services.tlp.pd`.
2. **Skeleton:** the toggle, the theme, the bar with workspaces, clock and tray, and the gate.
3. **Settings panels, system panel, notifications, OSD, modes and held modifiers.** These retire dunst, swayosd and the network, bluetooth and audio menus.
4. **Launcher,** which retires rofi, and the session panel.
5. **Lock,** which makes hyprlock the fallback only.
6. **Switch `xps15`.** After two weeks of daily use, delete the classic stack and its gates, then this file.

Issues for steps 3 to 6 are opened as each step approaches, because the spikes can change them.

## Risks

**Quickshell is pre-1.0** and says it will break things before 1.0. Use only core services, stay on the nixpkgs release, and treat upgrades as deliberate changes. The toggle keeps the classic stack one option away until step 6.

**The lock screen** is the one surface where a bug locks the user out. That is why it has three independent layers, and why they are tested by a spike before the lock ships.
