pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The system update that is built in the background and applied when asked.
Singleton {
  id: root

  // One of the states of nixos-upgrade-status, or nothing on a machine
  // without it.
  property string state: ""
  property string detail: ""

  readonly property bool ready: state === "ready" || state === "ready-reboot"
  readonly property bool busy: state === "applying" || state === "building"
  // A failure is a failed unit, and shown as one.
  readonly property bool pending: ready || state === "reboot" || state === "applying"

  function refresh(): void {
    reader.running = true;
  }

  function apply(): void {
    action.exec(["nixos-upgrade-waybar-click", "left"]);
  }

  function check(): void {
    action.exec(["nixos-upgrade-waybar-click", "right"]);
  }

  function log(): void {
    Quickshell.execDetached(["nixos-upgrade-waybar-click", "middle"]);
  }

  Process {
    id: reader

    command: ["nixos-upgrade-status"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!text)
          return;
        const answer = JSON.parse(text);
        root.state = answer.state;
        root.detail = answer.detail;
      }
    }
  }

  // This lasts as long as the work it starts.
  Process {
    id: action

    onStarted: soon.start()
    onExited: root.refresh()
  }

  Timer {
    id: soon

    interval: 500
    onTriggered: root.refresh()
  }

  Timer {
    interval: root.busy || Panels.name === "system" ? 5000 : 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }
}
