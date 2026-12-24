import QtQuick
import qs.theme

// Anything in a panel that can be clicked, or reached and pressed by keyboard.
Rectangle {
  id: root

  property color idleColor: "transparent"
  property color hoverColor: Theme.bgRaised

  signal clicked

  activeFocusOnTab: enabled
  color: mouse.containsMouse && enabled ? hoverColor : idleColor
  radius: Theme.radiusChip
  border.width: activeFocus ? Theme.borderWidth : 0
  border.color: Theme.accent

  Keys.onReturnPressed: clicked()
  Keys.onEnterPressed: clicked()
  Keys.onSpacePressed: clicked()

  MouseArea {
    id: mouse

    anchors.fill: parent
    hoverEnabled: true
    onClicked: root.clicked()
  }
}
