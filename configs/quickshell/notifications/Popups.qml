import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
import qs.theme
import qs.widgets

// The newest notifications, on the output in use and away from its bar. They never take the focus.
LazyLoader {
  id: root

  readonly property int most: 5

  active: Notifications.popups.length > 0

  PanelWindow {
    id: window

    readonly property bool barOnRight: OuterEdge.isRight(screen)

    screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    color: "transparent"
    implicitWidth: Theme.space * 44
    implicitHeight: column.height
    WlrLayershell.namespace: "quickshell:notifications"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: true
      left: window.barOnRight
      right: !window.barOnRight
    }

    margins {
      top: Theme.space
      left: Theme.space
      right: Theme.space
    }

    Column {
      id: column

      width: parent.width
      spacing: Theme.space

      Repeater {
        model: ScriptModel {
          values: Notifications.popups.slice(0, root.most)
        }

        Rectangle {
          id: popup

          required property var modelData

          width: parent.width
          height: card.height + 2 * Theme.spaceLoose
          radius: Theme.radiusSurface
          color: Theme.bgBase
          border.width: Theme.borderWidth
          border.color: modelData.critical ? Theme.dangerBright : Theme.border

          HoverHandler {
            onHoveredChanged: popup.modelData.held = hovered
          }

          // As dunst had it: left closes, middle opens, right closes them all.
          MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            onClicked: event => {
              const entry = popup.modelData;
              if (event.button === Qt.RightButton)
                Notifications.closePopups();
              else if (event.button === Qt.MiddleButton && entry.defaultAction)
                entry.invoke(entry.defaultAction);
              else
                entry.close();
            }
          }

          Card {
            id: card

            x: Theme.spaceLoose
            y: Theme.spaceLoose
            width: parent.width - 2 * Theme.spaceLoose
            height: implicitHeight
            entry: popup.modelData
          }
        }
      }

      Rectangle {
        visible: Notifications.popups.length > root.most
        width: parent.width
        height: Theme.space * 4
        radius: Theme.radiusSurface
        color: Theme.bgBase
        border.width: Theme.borderWidth
        border.color: Theme.border

        Label {
          anchors.centerIn: parent
          text: `${Notifications.popups.length - root.most} more, Super+M`
          color: Theme.fgSecondary
        }
      }
    }
  }
}
