pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Which panel is open, and where. One panel is open at a time.
Singleton {
  id: root

  property string name: ""
  property string output: ""
  // The part of the panel that is expanded, and the bar icon it hangs from.
  property string section: ""
  property string anchor: ""
  // Opened by a keybind, so the first choice should be ready to press.
  property bool byKeyboard: false

  function toggle(name: string, section: string, output: string, byKeyboard: bool): void {
    if (root.name === name && root.section === section && root.output === output) {
      close();
      return;
    }
    root.byKeyboard = byKeyboard;
    root.output = output;
    root.anchor = section;
    root.section = section;
    root.name = name;
  }

  function close(): void {
    name = "";
    section = "";
  }

  IpcHandler {
    target: "panels"

    function quickSettings(section: string): void {
      const output = Hyprland.focusedMonitor?.name ?? Quickshell.screens[0]?.name ?? "";
      root.toggle("quicksettings", section, output, true);
    }

    function close(): void {
      root.close();
    }
  }
}
