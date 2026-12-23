import QtQuick
import Quickshell
import qs.theme

Column {
  id: root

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
