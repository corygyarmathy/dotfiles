pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
  id: root

  readonly property alias night: night
  // Holds back notification popups. They still reach the history.
  property bool doNotDisturb: false
  // Each bar holds an idle inhibitor that follows this.
  property bool stayAwake: false

  IpcHandler {
    target: "modes"

    function toggleDoNotDisturb(): void {
      root.doNotDisturb = !root.doNotDisturb;
    }
  }

  // It also changes at the times in hyprsunset.conf, and does not say so.
  Timer {
    interval: 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: night.refresh()
  }

  CommandToggle {
    id: night

    // The evening temperature in configs/hyprsunset/hyprsunset.conf.
    readonly property int kelvin: 3800

    readCommand: ["hyprctl", "hyprsunset", "identity", "get"]
    // "identity" is the unfiltered screen.
    onText: "false"
    offText: "true"
    turnOn: ["hyprctl", "hyprsunset", "temperature", `${kelvin}`]
    turnOff: ["hyprctl", "hyprsunset", "identity"]
  }
}
