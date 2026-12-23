import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import qs.theme

// The tray, or one icon that opens it when the bar is too short to hold it.
Column {
  id: root

  required property real availableHeight

  readonly property int size: Theme.bar - Theme.space
  readonly property int count: SystemTray.items.values.length
  readonly property bool folded: count > 1 && count * (size + spacing) - spacing > availableHeight

  spacing: Theme.spaceHalf

  Repeater {
    model: root.folded ? null : SystemTray.items

    TrayIcon {
      size: root.size
    }
  }

  Rectangle {
    id: fold

    visible: root.folded
    width: root.size
    height: root.size
    radius: Theme.radiusChip
    color: popup.visible || mouse.containsMouse ? Theme.bgHover : "transparent"

    Text {
      anchors.centerIn: parent
      text: "\u{F01D8}" // dots-horizontal
      color: Theme.fgSecondary
      font.family: Theme.mono
      font.pixelSize: Theme.icon
    }

    MouseArea {
      id: mouse

      anchors.fill: parent
      hoverEnabled: true
      onClicked: popup.visible = !popup.visible
    }
  }

  PopupWindow {
    id: popup

    anchor.item: fold
    anchor.edges: Edges.Right
    anchor.gravity: Edges.Right
    grabFocus: true
    implicitWidth: items.width + 2 * Theme.space
    implicitHeight: items.height + 2 * Theme.space
    color: Theme.bgBase

    Row {
      id: items

      anchors.centerIn: parent
      spacing: Theme.spaceHalf

      Repeater {
        model: root.folded ? SystemTray.items : null

        TrayIcon {
          size: root.size
        }
      }
    }
  }
}
