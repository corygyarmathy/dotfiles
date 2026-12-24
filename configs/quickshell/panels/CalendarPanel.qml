import QtQuick
import Quickshell
import qs.notifications
import qs.services
import qs.theme
import qs.widgets

Panel {
  id: root

  panel: "calendar"

  Component.onCompleted: Notifications.markRead()

  Month {}

  SwitchRow {
    icon: Modes.doNotDisturb ? "\u{F009B}" : "\u{F009A}" // bell-off, bell
    label: "Do not disturb"
    detail: Modes.doNotDisturb ? "New notifications only go to this list" : ""
    on: Modes.doNotDisturb
    onClicked: Modes.doNotDisturb = !Modes.doNotDisturb
  }

  Item {
    width: parent.width
    height: Theme.space * 3

    Heading {
      height: parent.height
      text: Notifications.entries.length > 0 ? "Notifications" : "No notifications"
    }

    Pressable {
      visible: Notifications.entries.length > 0
      anchors.right: parent.right
      width: clear.width + 2 * Theme.space
      height: parent.height
      onClicked: Notifications.clear()

      Label {
        id: clear

        anchors.centerIn: parent
        text: "Clear all"
      }
    }
  }

  List {
    visible: Notifications.entries.length > 0

    Repeater {
      id: rows

      model: ScriptModel {
        values: Notifications.entries
      }

      Pressable {
        id: row

        required property var modelData
        required property int index

        function remove(): void {
          // The next one, so that Delete can be pressed again.
          if (activeFocus)
            (rows.itemAt(index + 1) ?? rows.itemAt(index - 1))?.forceActiveFocus(Qt.TabFocusReason);
          Notifications.remove(modelData);
        }

        width: parent?.width ?? 0
        height: card.height + 2 * Theme.space
        onClicked: {
          if (modelData.defaultAction) {
            modelData.invoke(modelData.defaultAction);
            Panels.close();
          }
        }
        Keys.onDeletePressed: remove()

        Card {
          id: card

          x: Theme.space
          y: Theme.space
          width: parent.width - 2 * Theme.space
          height: implicitHeight
          reserved: close.width
          entry: row.modelData
          detail: {
            const time = row.modelData.time;
            const today = time.toDateString() === new Date().toDateString();
            return Qt.formatDateTime(time, today ? "HH:mm" : "ddd d MMM, HH:mm");
          }
        }

        Pressable {
          id: close

          // Delete does this from the keyboard.
          activeFocusOnTab: false
          anchors.right: parent.right
          width: Theme.space * 3
          height: width
          hoverColor: Theme.bgHover
          onClicked: row.remove()

          Glyph {
            anchors.centerIn: parent
            text: "\u{F0156}" // close
          }
        }
      }
    }
  }
}
