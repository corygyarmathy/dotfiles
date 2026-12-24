import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// The projects that are open come first.
Source {
  id: root

  prefix: "@"
  name: "Projects"
  icon: "\u{F024B}" // folder
  hint: "Super+P"
  onOpened: reader.running = true

  Process {
    id: reader

    command: ["project-launcher", "list"]
    stdout: StdioCollector {
      onStreamFinished: root.items = text.split("\n").filter(l => l !== "").map(l => JSON.parse(l)).sort((a, b) => b.open - a.open || a.name.localeCompare(b.name)).map(p => ({
            key: p.slug,
            icon: p.open ? "\u{F0770}" : root.icon, // folder-open
            label: p.name,
            detail: p.open ? "Open" : "",
            run: () => Run.start(["project-launcher", "open", p.slug], "")
          }))
    }
  }
}
