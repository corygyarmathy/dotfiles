import QtQuick
import Quickshell
import qs.theme

// An icon on the bar, with an optional number below it and a tooltip that
// names it, its state and its keybind.
Rectangle {
  id: root

  required property string icon
  property string number: ""
  property color tone: Theme.fgSecondary
  property bool open: false
  required property string tip
  property string hint: ""

  signal clicked
  signal scrolled(up: bool)

  width: Theme.bar - Theme.space
  height: number === "" ? width : width + Theme.spaceLoose
  radius: Theme.radiusChip
  color: open || mouse.containsMouse ? Theme.bgHover : "transparent"

  Column {
    anchors.centerIn: parent

    Glyph {
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.icon
      color: root.tone
    }

    Text {
      visible: root.number !== ""
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.number
      color: root.tone
      font.family: Theme.mono
      font.pixelSize: Theme.textSmall
      font.bold: true
    }
  }

  MouseArea {
    id: mouse

    anchors.fill: parent
    hoverEnabled: true
    onClicked: root.clicked()
    onWheel: event => root.scrolled(event.angleDelta.y > 0)
  }

  Timer {
    id: delay

    interval: 400
    running: mouse.containsMouse && !root.open
  }

  LazyLoader {
    active: mouse.containsMouse && !root.open && !delay.running

    PopupWindow {
      anchor.item: root
      anchor.edges: Edges.Right
      anchor.gravity: Edges.Right
      anchor.margins.right: -Theme.space
      visible: true
      implicitWidth: text.width + 2 * Theme.space
      implicitHeight: text.height + Theme.space
      color: "transparent"
      // Only to be read.
      mask: Region {}

      Rectangle {
        anchors.fill: parent
        color: Theme.bgBase
        radius: Theme.radiusChip
        border.width: Theme.borderWidth
        border.color: Theme.border

        Column {
          id: text

          anchors.centerIn: parent

          Label {
            text: root.tip
          }

          Label {
            visible: text !== ""
            text: root.hint
            color: Theme.fgSecondary
          }
        }
      }
    }
  }
}
