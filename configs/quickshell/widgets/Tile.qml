import QtQuick
import qs.services
import qs.theme

// A quick settings tile. With a section it also has an arrow, which opens that
// section's list below the row.
Rectangle {
  id: root

  required property string icon
  required property string label
  required property string detail
  property bool on: false
  property bool available: true
  property string section: ""
  readonly property bool expanded: section !== "" && Panels.section === section

  signal toggled

  width: (parent.width - parent.spacing) / 2
  height: Theme.space * 6
  radius: Theme.radiusChip
  color: on && available ? Theme.bgHover : Theme.bgOverlay

  Pressable {
    enabled: root.available
    onClicked: root.toggled()

    anchors {
      left: parent.left
      right: more.visible ? more.left : parent.right
      top: parent.top
      bottom: parent.bottom
    }

    Glyph {
      id: glyph

      width: Theme.space * 3
      text: root.icon
      color: !root.available ? Theme.fgMuted : root.on ? Theme.accent : Theme.fgSecondary

      anchors {
        left: parent.left
        leftMargin: Theme.space
        verticalCenter: parent.verticalCenter
      }
    }

    Column {
      anchors {
        left: glyph.right
        leftMargin: Theme.space
        right: parent.right
        rightMargin: Theme.spaceHalf
        verticalCenter: parent.verticalCenter
      }

      Label {
        width: parent.width
        text: root.label
        font.bold: true
      }

      Label {
        width: parent.width
        text: root.available ? root.detail : "Unavailable"
        color: Theme.fgSecondary
      }
    }
  }

  Pressable {
    id: more

    visible: root.section !== ""
    enabled: visible && root.available
    width: Theme.space * 4
    idleColor: root.expanded ? Theme.bgRaised : "transparent"
    onClicked: Panels.section = root.expanded ? "" : root.section

    anchors {
      right: parent.right
      top: parent.top
      bottom: parent.bottom
    }

    Glyph {
      anchors.centerIn: parent
      text: root.expanded ? "\u{F0143}" : "\u{F0140}" // chevron-up, chevron-down
    }
  }
}
