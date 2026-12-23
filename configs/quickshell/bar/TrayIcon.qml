import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.theme

Rectangle {
  id: root

  required property SystemTrayItem modelData
  required property int size

  width: size
  height: size
  radius: Theme.radiusChip
  color: mouse.containsMouse ? Theme.bgHover : "transparent"

  IconImage {
    anchors.centerIn: parent
    implicitSize: Theme.icon
    source: root.modelData.icon
  }

  QsMenuAnchor {
    id: menu

    menu: root.modelData.menu
    anchor.item: root
    anchor.edges: Edges.Right
    anchor.gravity: Edges.Right
  }

  MouseArea {
    id: mouse

    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton

    onClicked: event => {
      const item = root.modelData;
      if (event.button === Qt.MiddleButton)
        item.secondaryActivate();
      else if (item.hasMenu && (event.button === Qt.RightButton || item.onlyMenu))
        menu.open();
      else if (event.button === Qt.LeftButton)
        item.activate();
    }
    onWheel: event => root.modelData.scroll(event.angleDelta.y, false)
  }
}
