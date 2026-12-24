import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.theme
import qs.widgets

// The programs using the most, to see what to stop. Stopping it is left to a
// real process monitor.
Column {
  id: root

  property string order: ["cpu", "temperature"].includes(Panels.origin) ? "cpu" : "memory"
  property var usage: ({
      memory: [],
      cpu: []
    })

  readonly property real cpuWidth: Theme.space * 12
  readonly property real memoryWidth: Theme.space * 11

  width: parent?.width ?? 0
  spacing: Theme.space

  // A column heading that sorts by its column.
  component Sorter: Pressable {
    id: sorter

    required property string key
    required property string text
    readonly property bool selected: root.order === key

    height: Theme.space * 3
    onClicked: root.order = key

    Label {
      anchors.fill: parent
      rightPadding: Theme.space
      horizontalAlignment: Text.AlignRight
      text: sorter.selected ? `↓ ${sorter.text}` : sorter.text
      color: sorter.selected ? Theme.accent : Theme.fgSecondary
      font.bold: true
    }
  }

  Process {
    running: true
    command: ["top-processes"]
    stdout: SplitParser {
      onRead: line => root.usage = JSON.parse(line)
    }
  }

  Item {
    width: parent.width
    height: Theme.space * 3

    Heading {
      height: parent.height
      text: "Using the most"
    }

    TextButton {
      anchors.right: parent.right
      text: "Open btop"
      onClicked: {
        Quickshell.execDetached(["term-run", "btop"]);
        Panels.close();
      }
    }
  }

  List {
    primary: false

    Item {
      width: parent?.width ?? 0
      height: Theme.space * 3

      Heading {
        height: parent.height
        text: "Program"
      }

      Row {
        anchors.right: parent.right

        Sorter {
          key: "cpu"
          text: "Processor"
          width: root.cpuWidth
        }

        Sorter {
          key: "memory"
          text: "Memory"
          width: root.memoryWidth
        }
      }
    }

    Repeater {
      // As many rows as there will be, so that the panel does not grow while
      // it is being read.
      model: 8

      Item {
        id: row

        required property int index
        readonly property var program: root.usage[root.order][index] ?? null

        width: parent?.width ?? 0
        height: Theme.space * 3

        Label {
          id: name

          x: Theme.space
          width: Math.min(implicitWidth, parent.width - x - owner.implicitWidth - cpu.width - memory.width - 2 * Theme.space)
          height: parent.height
          text: !row.program ? "" : row.program.count > 1 ? `${row.program.name} ×${row.program.count}` : row.program.name
        }

        // Only when it is not the user's own.
        Label {
          id: owner

          height: parent.height
          text: row.program?.user ?? ""
          color: Theme.fgSecondary
          anchors.left: name.right
          anchors.leftMargin: Theme.space
        }

        Label {
          id: cpu

          width: root.cpuWidth
          height: parent.height
          rightPadding: Theme.space
          horizontalAlignment: Text.AlignRight
          text: row.program ? `${row.program.cpu.toFixed(1)}%` : ""
          color: root.order === "cpu" ? Theme.fgPrimary : Theme.fgSecondary
          font.family: Theme.mono
          anchors.right: memory.left
        }

        Label {
          id: memory

          width: root.memoryWidth
          height: parent.height
          rightPadding: Theme.space
          horizontalAlignment: Text.AlignRight
          text: row.program ? Load.size(row.program.memory) : ""
          color: root.order === "memory" ? Theme.fgPrimary : Theme.fgSecondary
          font.family: Theme.mono
          anchors.right: parent.right
        }
      }
    }
  }
}
