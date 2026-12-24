import QtQuick
import Quickshell
import qs.theme

// One month, starting on this one.
Column {
  id: root

  property int offset: 0

  readonly property date today: clock.date
  readonly property date first: new Date(today.getFullYear(), today.getMonth() + offset, 1)
  readonly property int weekStart: Qt.locale().firstDayOfWeek
  // The cells before the first of the month.
  readonly property int lead: (first.getDay() - weekStart + 7) % 7
  readonly property int days: new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate()
  readonly property real cell: width / 7

  width: parent?.width ?? 0

  SystemClock {
    id: clock

    precision: SystemClock.Hours
  }

  Item {
    width: parent.width
    height: Theme.space * 4

    component Step: Pressable {
      required property string icon

      width: root.cell
      height: parent.height

      Glyph {
        anchors.centerIn: parent
        text: parent.icon
      }
    }

    Step {
      icon: "\u{F0141}" // chevron-left
      onClicked: root.offset--
    }

    // Back to this month.
    Pressable {
      x: root.cell
      width: parent.width - 2 * root.cell
      height: parent.height
      enabled: root.offset !== 0
      onClicked: root.offset = 0

      Label {
        anchors.centerIn: parent
        text: Qt.formatDate(root.first, "MMMM yyyy")
        font.pixelSize: Theme.textBody
        font.bold: true
      }
    }

    Step {
      anchors.right: parent.right
      icon: "\u{F0142}" // chevron-right
      onClicked: root.offset++
    }
  }

  Grid {
    columns: 7

    Repeater {
      model: 7

      Label {
        required property int index

        width: root.cell
        height: Theme.space * 3
        horizontalAlignment: Text.AlignHCenter
        text: Qt.locale().dayName((root.weekStart + index) % 7, Locale.ShortFormat)
        color: Theme.fgSecondary
        font.pixelSize: Theme.textSmall
      }
    }

    // Always six weeks, so that nothing below moves from month to month.
    Repeater {
      model: 42

      Item {
        id: day

        required property int index
        readonly property int number: index - root.lead + 1
        readonly property bool today: root.offset === 0 && number === root.today.getDate()

        width: root.cell
        height: Theme.space * 3

        Rectangle {
          visible: day.today
          anchors.centerIn: parent
          width: Theme.space * 4
          height: parent.height
          radius: Theme.radiusChip
          color: Theme.accent
        }

        Text {
          visible: day.number >= 1 && day.number <= root.days
          anchors.centerIn: parent
          text: day.number
          color: day.today ? Theme.bgBase : Theme.fgPrimary
          font.family: Theme.mono
          font.pixelSize: Theme.textDetail
          font.bold: day.today
        }
      }
    }
  }
}
