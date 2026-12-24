pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Which panel is open, and on which output. One panel is open at a time.
Singleton {
  id: root

  property string name: ""
  property string output: ""
  // Opened by a keybind, so the first choice should be ready to press.
  property bool byKeyboard: false

  function toggle(name: string, output: string, byKeyboard: bool): void {
    if (root.name === name && root.output === output) {
      close();
      return;
    }
    root.byKeyboard = byKeyboard;
    root.output = output;
    root.name = name;
  }

  function close(): void {
    name = "";
  }

  function focusedOutput(): string {
    return Hyprland.focusedMonitor?.name ?? Quickshell.screens[0]?.name ?? "";
  }

  IpcHandler {
    target: "panels"

    function toggle(panel: string): void {
      root.toggle(panel, root.focusedOutput(), true);
    }

    function close(): void {
      root.close();
    }
  }
}
