pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The systemd units that have failed.
Singleton {
  id: root

  readonly property var failed: [...user.units, ...system.units]

  // After a unit was restarted or dismissed from here.
  signal acted

  function refresh(): void {
    user.running = true;
    system.running = true;
  }

  function systemctl(unit: var, verb: string): void {
    action.exec(["systemctl", ...unit.scope, verb, "--", unit.name]);
  }

  component Reader: Process {
    id: reader

    required property var scope
    property var units: []

    command: ["systemctl", ...scope, "--failed", "--output=json"]
    stdout: StdioCollector {
      onStreamFinished: {
        let found;
        try {
          found = JSON.parse(text);
        } catch (e) {
          // It did not answer, which says nothing about the units.
          return;
        }
        reader.units = found.map(u => ({
              key: [...reader.scope, u.unit].join(" "),
              scope: reader.scope,
              name: u.unit,
              description: u.description
            }));
      }
    }
  }

  Reader {
    id: user

    scope: ["--user"]
  }

  Reader {
    id: system

    scope: []
  }

  Process {
    id: action

    onExited: {
      root.refresh();
      root.acted();
    }
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }
}
