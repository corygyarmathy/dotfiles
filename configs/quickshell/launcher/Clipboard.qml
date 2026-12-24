import QtQuick
import Quickshell
import Quickshell.Io

Source {
  id: root

  prefix: ";"
  name: "Clipboard history"
  icon: "\u{F014C}" // content-copy
  hint: "Super+Shift+V"
  onOpened: reader.running = true

  Process {
    id: reader

    command: ["cliphist", "list"]
    stdout: StdioCollector {
      onStreamFinished: root.items = text.split("\n").filter(l => l !== "").map(line => {
        const [id, ...preview] = line.split("\t");
        const image = /^\[\[ binary data (.*) \]\]$/.exec(preview.join(" "));
        return {
          icon: image ? "\u{F02E9}" : root.icon, // image
          label: image ? `Image, ${image[1]}` : preview.join(" "),
          run: () => Quickshell.execDetached(["sh", "-c", 'cliphist decode "$1" | wl-copy', "sh", id])
        };
      })
    }
  }
}
