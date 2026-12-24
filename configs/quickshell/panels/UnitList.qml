import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.theme
import qs.widgets

// The failed units. Choosing one shows the end of its journal.
List {
  id: root

  // The key of the unit whose journal is shown.
  property string shown: Units.failed.length === 1 ? Units.failed[0].key : ""

  Repeater {
    model: ScriptModel {
      objectProp: "key"
      values: Units.failed
    }

    Column {
      id: entry

      required property var modelData
      readonly property bool open: root.shown === modelData.key

      width: parent?.width ?? 0

      function journal(lines: int): var {
        return ["journalctl", ...modelData.scope, `--unit=${modelData.name}`, `--lines=${lines}`, "--no-pager"];
      }

      onOpenChanged: {
        if (open)
          reader.running = true;
      }

      // It may have failed again, with something new to say.
      Connections {
        target: Units

        function onActed(): void {
          if (entry.open)
            reader.running = true;
        }
      }

      Process {
        id: reader

        command: [...entry.journal(10), "--output=cat"]
        stdout: StdioCollector {
          id: journal
        }
      }

      ListRow {
        icon: entry.open ? "\u{F0140}" : "\u{F0142}" // chevron-down, chevron-right
        label: entry.modelData.name
        detail: entry.modelData.scope.length > 0 ? "Yours" : "System"
        selected: entry.open
        onClicked: root.shown = entry.open ? "" : entry.modelData.key
      }

      Label {
        visible: entry.open
        width: parent.width
        padding: Theme.space
        wrapMode: Text.Wrap
        text: journal.text.trim() || "Nothing in its journal"
        color: Theme.fgSecondary
        font.family: Theme.mono
        font.pixelSize: Theme.textSmall
      }

      Row {
        visible: entry.open
        spacing: Theme.space
        leftPadding: Theme.space
        bottomPadding: Theme.space

        TextButton {
          text: "Full journal"
          onClicked: {
            Quickshell.execDetached(["term-run", ...entry.journal(200)]);
            Panels.close();
          }
        }

        TextButton {
          text: "Restart"
          onClicked: entry.act("restart")
        }

        TextButton {
          text: "Dismiss"
          onClicked: entry.act("reset-failed")
        }
      }

      function act(verb: string): void {
        Units.systemctl(modelData, verb);
        // A system unit asks for a password, and the panel would keep the
        // keyboard from it.
        if (modelData.scope.length === 0)
          Panels.close();
      }
    }
  }
}
