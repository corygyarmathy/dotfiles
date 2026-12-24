import QtQuick
import qs.theme

Pressable {
  id: root

  required property string text
  property bool selected: false

  width: label.width + 2 * Theme.space
  height: Theme.space * 3
  idleColor: selected ? Theme.bgHover : Theme.bgRaised
  hoverColor: Theme.bgHover

  Label {
    id: label

    anchors.centerIn: parent
    text: root.text
  }
}
