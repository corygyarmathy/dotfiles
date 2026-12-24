import QtQuick
import Quickshell
import Quickshell.Io

// The keybinds that are deployed, to be read.
Source {
  id: root

  prefix: "?"
  name: "Keybinds"
  icon: "\u{F030C}" // keyboard
  hint: "Super+/"
  onOpened: reader.running = true

  Process {
    id: reader

    command: ["keybind-sheet-parse", "--json"]
    stdout: StdioCollector {
      onStreamFinished: root.items = text.split("\n").filter(l => l !== "").map(l => JSON.parse(l)).map(b => ({
            icon: root.icon,
            label: b.action,
            note: b.section,
            detail: b.key.split(" + ").join("+")
          }))
    }
  }
}
