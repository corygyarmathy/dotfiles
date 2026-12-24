import QtQuick
import Quickshell
import qs.services
import qs.theme

// Something on the bar that can be pressed, with a tooltip that names it, its
// state and its keybind.
Rectangle {
  id: root

  property bool open: false
  required property string tip
  property string hint: ""

  signal clicked
  // Any other mouse button.
  signal otherClicked(button: int)
  signal scrolled(up: bool)

  width: Theme.bar - Theme.space
  radius: Theme.radiusChip
  color: open || mouse.containsMouse ? Theme.bgHover : "transparent"

  MouseArea {
    id: mouse

    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    onClicked: event => event.button === Qt.LeftButton ? root.clicked() : root.otherClicked(event.button)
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
      anchor.edges: OuterEdge.inward(root.QsWindow.window?.screen)
      anchor.gravity: anchor.edges
      anchor.margins.left: -Theme.space
      anchor.margins.right: -Theme.space
      visible: true
      implicitWidth: lines.width + 2 * Theme.space
      implicitHeight: lines.height + Theme.space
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
          id: lines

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
