import QtQuick
import qs.theme

// An icon on the bar, with an optional number below it.
BarButton {
  id: root

  required property string icon
  property string number: ""
  property color tone: Theme.fgSecondary

  height: number === "" ? width : width + Theme.spaceLoose

  Column {
    anchors.centerIn: parent

    Glyph {
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.icon
      color: root.tone
    }

    Text {
      visible: root.number !== ""
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.number
      color: root.tone
      font.family: Theme.mono
      font.pixelSize: Theme.textSmall
      font.bold: true
    }
  }
}
