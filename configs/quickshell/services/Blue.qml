pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth

Singleton {
  id: root

  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool on: adapter?.enabled ?? false
  readonly property var paired: (adapter?.devices.values ?? []).filter(d => d.paired)
  readonly property var connected: paired.filter(d => d.connected)

  readonly property string summary: !adapter ? "No adapter" : !on ? "Off" : connected.map(d => d.name).join(", ") || "Not connected"
  readonly property string icon: !on ? "\u{F00B2}" : connected.length > 0 ? "\u{F00B1}" : "\u{F00AF}"

  function deviceIcon(device: var): string {
    if (/head|audio/.test(device.icon))
      return "\u{F02CB}";
    if (/gaming/.test(device.icon))
      return "\u{F0297}";
    if (/mouse/.test(device.icon))
      return "\u{F037D}";
    if (/keyboard/.test(device.icon))
      return "\u{F030C}";
    return /phone/.test(device.icon) ? "\u{F03F2}" : "\u{F00AF}";
  }

  function toggle(): void {
    if (adapter)
      adapter.enabled = !adapter.enabled;
  }
}
