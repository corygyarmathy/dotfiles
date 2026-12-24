import QtQuick
import Quickshell.Widgets
import qs.services
import qs.theme
import qs.widgets

// What a notification says and offers, as a popup and in the history.
Item {
  id: root

  required property var entry
  // Space at the end of the first line for whatever the owner puts there.
  property real reserved: 0
  property int bodyLines: 6
  property string detail: ""

  implicitHeight: Math.max(image.visible ? image.height : 0, lines.height)

  IconImage {
    id: image

    visible: root.entry.icon !== ""
    implicitSize: Theme.space * 4
    source: root.entry.icon
  }

  Column {
    id: lines

    spacing: Theme.spaceHalf

    anchors {
      left: image.visible ? image.right : parent.left
      leftMargin: image.visible ? Theme.space : 0
      right: parent.right
    }

    Column {
      width: parent.width

      Label {
        visible: text !== ""
        width: parent.width - root.reserved
        text: [root.entry.source.appName, root.detail].filter(t => t !== "").join(" · ")
        color: Theme.fgSecondary
        font.pixelSize: Theme.textSmall
      }

      Label {
        width: parent.width
        text: root.entry.source.summary
        font.bold: true
        wrapMode: Text.Wrap
        maximumLineCount: 2
      }

      Label {
        visible: text !== ""
        width: parent.width
        text: root.entry.body
        textFormat: Text.StyledText
        wrapMode: Text.Wrap
        maximumLineCount: root.bodyLines
      }
    }

    Rectangle {
      visible: root.entry.progress >= 0
      width: parent.width
      height: Theme.space
      radius: height / 2
      color: Theme.bgRaised

      Rectangle {
        width: parent.width * Math.min(100, root.entry.progress) / 100
        height: parent.height
        radius: parent.radius
        color: Theme.accent
      }
    }

    Flow {
      visible: root.entry.actions.length > 0
      width: parent.width
      spacing: Theme.spaceHalf

      Repeater {
        model: root.entry.actions

        Pressable {
          id: button

          required property var modelData

          width: Math.min(name.implicitWidth + 2 * Theme.space, parent.width)
          height: Theme.space * 3
          idleColor: Theme.bgRaised
          hoverColor: Theme.bgHover
          onClicked: root.entry.invoke(modelData)

          Label {
            id: name

            anchors.centerIn: parent
            width: Math.min(implicitWidth, button.width - Theme.space)
            // Senders often leave the default action without a useful name,
            // because most daemons do not show it.
            text: button.modelData.identifier === "default" && ["", "default"].includes(button.modelData.text.toLowerCase()) ? "Open" : button.modelData.text
          }
        }
      }
    }
  }
}
