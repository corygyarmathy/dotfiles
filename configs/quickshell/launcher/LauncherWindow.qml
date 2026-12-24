import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import qs.services
import qs.theme
import qs.widgets

// Always the same size, so that nothing moves while typing. It is kept while
// hidden, because making it takes longer than showing it.
PanelWindow {
  id: root

  readonly property int rows: 12
  readonly property real rowHeight: Theme.space * 4

  visible: Launcher.open
  screen: Quickshell.screens.find(s => s.name === Panels.output) ?? null
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "quickshell:launcher"
  // Above a fullscreen window.
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  implicitWidth: Theme.space * 88
  implicitHeight: input.height + rows * rowHeight + 3 * Theme.spaceLoose

  HyprlandFocusGrab {
    active: Launcher.open
    windows: [root]
    onCleared: {
      if (Launcher.open)
        Panels.close();
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: Theme.radiusSurface
    color: Theme.bgBase
    border.width: Theme.borderWidth
    border.color: Theme.border

    Rectangle {
      id: input

      height: Theme.space * 5
      radius: Theme.radiusChip
      color: Theme.bgSurface

      anchors {
        top: parent.top
        left: parent.left
        right: parent.right
        margins: Theme.spaceLoose
      }

      Glyph {
        id: glyph

        x: Theme.space
        width: Theme.space * 3
        height: parent.height
        text: Launcher.source.icon
        color: Theme.accent
      }

      TextInput {
        id: field

        focus: true
        clip: true
        color: Theme.fgPrimary
        selectionColor: Theme.accent
        selectedTextColor: Theme.bgBase
        font.family: Theme.sans
        font.pixelSize: Theme.textBody

        anchors {
          left: glyph.right
          leftMargin: Theme.space
          right: mode.left
          rightMargin: Theme.space
          verticalCenter: parent.verticalCenter
        }

        onTextEdited: Launcher.query = text

        // A binding would end with the first key typed.
        function follow(): void {
          if (text !== Launcher.query)
            text = Launcher.query;
          cursorPosition = text.length;
        }

        Component.onCompleted: follow()

        Connections {
          target: Launcher

          function onQueryChanged(): void {
            if (field.text !== Launcher.query)
              field.follow();
          }
        }

        Keys.onPressed: event => {
          const control = event.modifiers & Qt.ControlModifier;
          const move = {
            [Qt.Key_Down]: 1,
            [Qt.Key_Tab]: 1,
            [Qt.Key_Up]: -1,
            [Qt.Key_Backtab]: -1,
            [Qt.Key_PageDown]: root.rows,
            [Qt.Key_PageUp]: -root.rows
          }[event.key] ?? (control ? {
              [Qt.Key_N]: 1,
              [Qt.Key_J]: 1,
              [Qt.Key_P]: -1,
              [Qt.Key_K]: -1
            }[event.key] : undefined);
          if (move !== undefined)
            list.move(move);
          else if (event.key === Qt.Key_Escape)
            Panels.close();
          else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
            list.choose(list.current);
          else
            return;
          event.accepted = true;
        }

        Label {
          visible: field.text === ""
          anchors.fill: parent
          text: "Search applications, type a sum, or / for more"
          color: Theme.fgSecondary
          font.pixelSize: Theme.textBody
        }
      }

      Label {
        id: mode

        height: parent.height
        text: Launcher.source.name
        color: Theme.fgSecondary
        anchors.right: parent.right
        anchors.rightMargin: Theme.space
      }
    }

    // The rows are fixed and scrolling changes what they show. Making new ones
    // for every key typed would take longer than finding the results.
    Column {
      id: list

      readonly property int count: Launcher.results.length
      property int current: 0
      // The result in the first row.
      property int first: 0

      anchors {
        top: input.bottom
        left: parent.left
        right: parent.right
        bottom: parent.bottom
        margins: Theme.spaceLoose
      }

      // What was typed decides the first row, whatever was selected before.
      Connections {
        target: Launcher

        function onResultsChanged(): void {
          list.current = 0;
          list.first = 0;
        }
      }

      function scroll(to: int): void {
        first = Math.max(0, Math.min(count - root.rows, to));
      }

      function move(by: int): void {
        if (count === 0)
          return;
        // One step past an end goes to the other end, and a page stops there.
        const to = current + by;
        current = Math.abs(by) === 1 ? (to + count) % count : Math.max(0, Math.min(count - 1, to));
        if (current < first)
          scroll(current);
        else if (current >= first + root.rows)
          scroll(current - root.rows + 1);
      }

      function choose(index: int): void {
        const item = Launcher.results[index];
        if (item)
          Launcher.choose(item);
      }

      WheelHandler {
        onWheel: event => list.scroll(list.first + (event.angleDelta.y > 0 ? -3 : 3))
      }

      Repeater {
        model: root.rows

        Rectangle {
          id: row

          required property int index
          readonly property int at: list.first + index
          readonly property var item: Launcher.results[at] ?? null

          width: list.width
          height: root.rowHeight
          radius: Theme.radiusChip
          color: !item ? "transparent" : at === list.current ? Theme.bgHover : mouse.containsMouse ? Theme.bgRaised : "transparent"

          Item {
            id: picture

            x: Theme.space
            width: Theme.space * 3
            height: parent.height

            IconImage {
                anchors.centerIn: parent
              implicitSize: Theme.space * 3
              source: row.item?.image ?? ""
              // The names do not wait for the pictures.
              asynchronous: true
            }

            Glyph {
              anchors.centerIn: parent
              visible: !row.item?.image
              text: row.item?.icon ?? ""
            }
          }

          Label {
            id: name

            width: Math.min(implicitWidth, detail.x - x - Theme.space)
            height: parent.height
            text: row.item?.label ?? ""
            font.pixelSize: Theme.textBody
            anchors.left: picture.right
            anchors.leftMargin: Theme.space
          }

          Label {
            height: parent.height
            text: row.item?.note ?? ""
            color: Theme.fgSecondary

            anchors {
              left: name.right
              leftMargin: Theme.space
              right: detail.left
              rightMargin: Theme.space
            }
          }

          Label {
            id: detail

            height: parent.height
            text: row.item?.detail ?? ""
            color: Theme.fgSecondary
            anchors.right: parent.right
            anchors.rightMargin: Theme.space
          }

          MouseArea {
            id: mouse

            anchors.fill: parent
            hoverEnabled: true
            onClicked: list.choose(row.at)
          }
        }
      }
    }

    Label {
      // Not while a list is still being read.
      visible: list.count === 0 && Launcher.words !== ""
      anchors.centerIn: list
      text: "Nothing found"
      color: Theme.fgSecondary
    }
  }
}
