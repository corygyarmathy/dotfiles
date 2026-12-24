pragma Singleton

import QtQuick
import Quickshell

Singleton {
  id: root

  readonly property alias night: night
  readonly property alias doNotDisturb: doNotDisturb
  // Each bar holds an idle inhibitor that follows this.
  property bool stayAwake: false

  function refresh(): void {
    night.refresh();
    doNotDisturb.refresh();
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
