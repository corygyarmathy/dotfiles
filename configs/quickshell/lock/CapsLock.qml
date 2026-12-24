pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Qt reports the key, but not whether the lock is on.
Singleton {
  id: root

  property bool on: false

  function refresh(): void {
    devices.running = true;
  }

  Component.onCompleted: refresh()

  Process {
    id: devices

    command: ["hyprctl", "devices", "-j"]

    stdout: StdioCollector {
      onStreamFinished: root.on = text !== "" && JSON.parse(text).keyboards.some(k => k.capsLock)
    }
  }
}
