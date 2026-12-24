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
  // The attention icon that opened it, or nothing for the panel's own icon.
  property string origin: ""
  // Opened by a keybind, so the first choice should be ready to press.
  property bool byKeyboard: false

  function toggle(name: string, output: string, byKeyboard: bool): void {
    if (root.name === name && root.output === output) {
      close();
      return;
    }
    show(name, output, byKeyboard, "");
  }

  function show(name: string, output: string, byKeyboard: bool, origin: string): void {
    // Closed first, because a panel that is open does not move.
    close();
    root.byKeyboard = byKeyboard;
    root.origin = origin;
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
