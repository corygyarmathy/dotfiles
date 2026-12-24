import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import qs.services
import qs.theme
import qs.widgets

// Always the same size, so that nothing moves while typing.
PanelWindow {
  id: root

  readonly property int rows: 12
  readonly property real rowHeight: Theme.space * 4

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
    active: true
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
            list.choose(list.currentIndex);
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

    ListView {
      id: list

      model: Launcher.results
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      highlightMoveDuration: 0
      highlightResizeDuration: 0

      anchors {
        top: input.bottom
        left: parent.left
        right: parent.right
        bottom: parent.bottom
        margins: Theme.spaceLoose
      }

      // What was typed decides the first row, whatever was selected before.
      onModelChanged: {
        currentIndex = Launcher.results.length > 0 ? 0 : -1;
        positionViewAtBeginning();
      }

      function move(by: int): void {
        if (count === 0)
          return;
        // One step past an end goes to the other end, and a page stops there.
        const to = currentIndex + by;
        currentIndex = Math.abs(by) === 1 ? (to + count) % count : Math.max(0, Math.min(count - 1, to));
      }

      function choose(index: int): void {
        const item = Launcher.results[index];
        if (item)
          Launcher.choose(item);
      }

      delegate: Rectangle {
        id: row

        required property var modelData
        required property int index

        width: list.width
        height: root.rowHeight
        radius: Theme.radiusChip
        color: ListView.isCurrentItem ? Theme.bgHover : mouse.containsMouse ? Theme.bgRaised : "transparent"

        Item {
          id: picture

          x: Theme.space
          width: Theme.space * 3
          height: parent.height

          IconImage {
            anchors.centerIn: parent
            visible: source.toString() !== ""
            implicitSize: Theme.space * 3
            source: row.modelData.image ?? ""
          }

          Glyph {
            anchors.centerIn: parent
            visible: !row.modelData.image
            text: row.modelData.icon
          }
        }

        Label {
          id: name

          width: Math.min(implicitWidth, detail.x - x - Theme.space)
          height: parent.height
          text: row.modelData.label
          font.pixelSize: Theme.textBody
          anchors.left: picture.right
          anchors.leftMargin: Theme.space
        }

        Label {
          height: parent.height
          text: row.modelData.note ?? ""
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
          text: row.modelData.detail ?? ""
          color: Theme.fgSecondary
          anchors.right: parent.right
          anchors.rightMargin: Theme.space
        }

        MouseArea {
          id: mouse

          anchors.fill: parent
          hoverEnabled: true
          onClicked: list.choose(row.index)
        }
      }
    }

    Label {
      visible: list.count === 0
      anchors.centerIn: list
      text: "Nothing found"
      color: Theme.fgSecondary
    }
  }
}
