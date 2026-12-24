pragma Singleton

import Quickshell
import Quickshell.Hyprland

// Ways to leave the session. The ones that lose work come last.
Singleton {
  readonly property var actions: [
    {
      icon: "\u{F033E}", // lock
      label: "Lock",
      run: () => Quickshell.execDetached(["loginctl", "lock-session"])
    },
    {
      icon: "\u{F04B2}", // sleep
      label: "Suspend",
      run: () => Quickshell.execDetached(["systemctl", "suspend"])
    },
    {
      icon: "\u{F0343}", // logout
      label: "Log out",
      run: () => Hyprland.dispatch("hl.dsp.exit()")
    },
    {
      icon: "\u{F0709}", // restart
      label: "Reboot",
      run: () => Quickshell.execDetached(["systemctl", "reboot"])
    },
    {
      icon: "\u{F0425}", // power
      label: "Power off",
      run: () => Quickshell.execDetached(["systemctl", "poweroff"])
    }
  ]
}
