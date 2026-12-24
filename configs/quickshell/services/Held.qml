pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The modifier keys being held.
Singleton {
  id: root

  property var keys: []
  readonly property bool any: keys.length > 0

  Process {
    id: reader

    running: true
    command: ["held-modifiers"]
    stdout: SplitParser {
      onRead: line => root.keys = line === "none" ? [] : line.split(" ")
    }
    onExited: {
      root.keys = [];
      retry.start();
    }
  }

  Timer {
    id: retry

    interval: 10000
    onTriggered: reader.running = true
  }
}
