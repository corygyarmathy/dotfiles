import QtQuick
import qs.theme

// A row that turns something on or off.
Pressable {
  id: root

  required property string icon
  required property string label
  property string detail: ""
  property bool on: false
  property bool available: true

  width: parent?.width ?? 0
  height: Theme.space * 5
  enabled: available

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
      right: track.left
      rightMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }

    Label {
      width: parent.width
      text: root.label
      font.bold: true
    }

    Label {
      visible: text !== ""
      width: parent.width
      text: root.available ? root.detail : "Unavailable"
      color: Theme.fgSecondary
    }
  }

  Rectangle {
    id: track

    visible: root.available
    width: Theme.space * 4
    height: Theme.spaceLoose
    radius: height / 2
    color: root.on ? Theme.accent : Theme.bgRaised

    anchors {
      right: parent.right
      rightMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }

    Rectangle {
      readonly property real inset: Theme.borderWidth

      x: root.on ? parent.width - width - inset : inset
      y: inset
      width: height
      height: parent.height - 2 * inset
      radius: height / 2
      color: root.on ? Theme.bgBase : Theme.fgSecondary
    }
  }
}
