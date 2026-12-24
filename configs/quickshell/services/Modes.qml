pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
  id: root

  readonly property alias night: night
  readonly property alias doNotDisturb: doNotDisturb
  // Each bar holds an idle inhibitor that follows this.
  property bool stayAwake: false

  IpcHandler {
    target: "modes"

    function toggleDoNotDisturb(): void {
      doNotDisturb.toggle();
    }
  }

  // Dunst can also be paused from outside the shell, and does not say so.
  Timer {
    interval: 5000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: doNotDisturb.refresh()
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

  CommandToggle {
    id: doNotDisturb

    readCommand: ["dunstctl", "is-paused"]
    onText: "true"
    offText: "false"
    turnOn: ["dunstctl", "set-paused", "true"]
    turnOff: ["dunstctl", "set-paused", "false"]
  }
}
