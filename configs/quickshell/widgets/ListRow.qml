import QtQuick
import qs.theme

Pressable {
  id: root

  required property string icon
  required property string label
  property string detail: ""
  property bool selected: false

  width: parent?.width ?? 0
  height: Theme.space * 4
  idleColor: selected ? Theme.bgHover : "transparent"

  Glyph {
    id: glyph

    width: Theme.space * 3
    text: root.icon
    color: root.selected ? Theme.accent : Theme.fgSecondary

    anchors {
      left: parent.left
      leftMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }
  }

  Label {
    text: root.label

    anchors {
      left: glyph.right
      leftMargin: Theme.space
      right: detail.left
      rightMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }
  }

  Label {
    id: detail

    text: root.detail
    color: Theme.fgSecondary

    anchors {
      right: parent.right
      rightMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }
  }
}
