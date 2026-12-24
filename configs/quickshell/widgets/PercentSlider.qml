import QtQuick
import qs.theme

// An icon, a name, and a value from 0 to 100.
Item {
  id: root

  required property string icon
  required property string label
  required property int value
  property bool available: true
  // Whether pressing the icon does something.
  property bool iconPressable: false

  signal moved(percent: int)
  signal iconClicked

  width: parent?.width ?? 0
  height: Theme.space * 3

  Pressable {
    id: button

    // In line with the rows of a list.
    x: Theme.space
    width: Theme.space * 3
    height: parent.height
    enabled: root.iconPressable
    onClicked: root.iconClicked()

    Glyph {
      anchors.centerIn: parent
      text: root.icon
    }
  }

  Label {
    id: name

    width: Theme.space * 10
    height: parent.height
    text: root.label
    color: Theme.fgSecondary
    anchors.left: button.right
    anchors.leftMargin: Theme.space
  }

  Item {
    id: track

    readonly property real fraction: Math.max(0, Math.min(1, root.value / 100))

    height: parent.height
    activeFocusOnTab: root.available
    Keys.onLeftPressed: root.moved(root.value - 5)
    Keys.onRightPressed: root.moved(root.value + 5)

    anchors {
      left: name.right
      leftMargin: Theme.space
      right: number.left
      rightMargin: Theme.space
    }

    Rectangle {
      width: parent.width
      height: Theme.space
      radius: height / 2
      color: Theme.bgRaised
      anchors.verticalCenter: parent.verticalCenter

      Rectangle {
        visible: root.available
        width: parent.width * track.fraction
        height: parent.height
        radius: parent.radius
        color: Theme.accent
      }
    }

    Rectangle {
      visible: root.available
      width: Theme.spaceLoose
      height: width
      radius: width / 2
      x: (parent.width - width) * track.fraction
      color: Theme.fgPrimary
      border.width: track.activeFocus ? Theme.borderWidth : 0
      border.color: Theme.accent
      anchors.verticalCenter: parent.verticalCenter
    }

    MouseArea {
      function move(x: real): void {
        root.moved(Math.round(Math.max(0, Math.min(1, x / width)) * 100));
      }

      anchors.fill: parent
      enabled: root.available
      // Or dragging it would scroll the panel.
      preventStealing: true
      onPressed: event => move(event.x)
      onPositionChanged: event => move(event.x)
      onWheel: event => root.moved(root.value + (event.angleDelta.y > 0 ? 5 : -5))
    }
  }

  Label {
    id: number

    width: Theme.space * 4
    height: parent.height
    horizontalAlignment: Text.AlignRight
    text: root.available ? root.value : "–"
    font.family: Theme.mono
    font.bold: true
    anchors.right: parent.right
    anchors.rightMargin: Theme.space
  }
}
