import QtQuick
import Quickshell
import qs.services
import qs.theme
import qs.widgets

BarButton {
  id: root

  required property string output

  height: lines.height + Theme.space
  open: Panels.name === "calendar" && Panels.output === output
  tip: Qt.formatDateTime(clock.date, "dddd d MMMM yyyy")
  hint: `${Notifications.unread > 0 ? `${Notifications.unread} unread` : "Calendar and notifications"}, Super+M`
  onClicked: Panels.toggle("calendar", output, false)

  component Line: Text {
    required property string format

    anchors.horizontalCenter: parent.horizontalCenter
    text: Qt.formatDateTime(clock.date, format)
    color: Theme.fgSecondary
    font.family: Theme.mono
    font.pixelSize: Theme.textSmall
    font.bold: true
  }

  SystemClock {
    id: clock

    precision: SystemClock.Minutes
  }

  Column {
    id: lines

    anchors.centerIn: parent

    Line {
      format: "HH"
      color: Theme.fgPrimary
      font.pixelSize: Theme.textBody
    }

    Line {
      format: "mm"
      color: Theme.fgPrimary
      font.pixelSize: Theme.textBody
    }

    Item {
      width: 1
      height: Theme.spaceHalf
    }

    Line {
      format: "ddd"
    }

    Line {
      format: "d"
    }
  }

  // Something arrived and has not been looked at.
  Rectangle {
    visible: Notifications.unread > 0
    anchors.top: parent.top
    anchors.right: parent.right
    width: Theme.space
    height: width
    radius: width / 2
    color: Theme.accent
  }
}
