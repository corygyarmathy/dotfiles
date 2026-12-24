import QtQuick
import qs.theme

// A reading from 0 to 100, with a mark where it starts to be a problem.
Item {
  id: root

  required property string icon
  required property string label
  required property var reading
  property string unit: "%"
  property string detail: ""

  readonly property color tone: reading.high ? Theme.warning : Theme.fgSecondary

  width: parent?.width ?? 0
  height: Theme.space * 3

  Glyph {
    id: glyph

    x: Theme.space
    width: Theme.space * 3
    height: parent.height
    text: root.icon
    color: root.tone
  }

  Label {
    id: name

    width: Theme.space * 10
    height: parent.height
    text: root.label
    color: Theme.fgSecondary
    anchors.left: glyph.right
    anchors.leftMargin: Theme.space
  }

  Rectangle {
    id: track

    height: Theme.space
    radius: height / 2
    color: Theme.bgRaised

    anchors {
      left: name.right
      leftMargin: Theme.space
      right: number.left
      rightMargin: Theme.space
      verticalCenter: parent.verticalCenter
    }

    Rectangle {
      width: parent.width * Math.max(0, Math.min(1, root.reading.value / 100))
      height: parent.height
      radius: parent.radius
      color: root.reading.high ? Theme.warning : Theme.accent
    }

    Rectangle {
      x: parent.width * root.reading.limit / 100
      width: Theme.borderWidth
      height: Theme.spaceLoose
      color: Theme.fgSecondary
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  Label {
    id: number

    width: Theme.space * 5
    height: parent.height
    horizontalAlignment: Text.AlignRight
    text: root.reading.known ? `${root.reading.value}${root.unit}` : "–"
    color: root.reading.high ? Theme.warning : Theme.fgPrimary
    font.family: Theme.mono
    font.bold: true
    anchors.right: detail.left
    anchors.rightMargin: Theme.space
  }

  Label {
    id: detail

    width: Theme.space * 9
    height: parent.height
    text: root.detail
    color: Theme.fgSecondary
    anchors.right: parent.right
  }
}
