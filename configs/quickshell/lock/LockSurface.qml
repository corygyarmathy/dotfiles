import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.theme
import qs.widgets

WlSessionLockSurface {
  id: root

  color: Theme.bgBase

  Image {
    anchors.fill: parent
    source: "background.jpg"
    fillMode: Image.PreserveAspectCrop
  }

  // Nothing here is clicked.
  HoverHandler {
    cursorShape: Qt.BlankCursor
  }

  SystemClock {
    id: clock

    precision: SystemClock.Minutes
  }

  Column {
    anchors.centerIn: parent
    width: Theme.space * 40
    spacing: Theme.space

    Label {
      anchors.horizontalCenter: parent.horizontalCenter
      text: Qt.formatDateTime(clock.date, "HH:mm")
      font.family: Theme.mono
      font.pixelSize: Theme.textClock
    }

    Label {
      anchors.horizontalCenter: parent.horizontalCenter
      text: Qt.formatDateTime(clock.date, "dddd d MMMM")
      font.pixelSize: Theme.icon
    }

    Item {
      width: 1
      height: Theme.spaceLoose
    }

    Rectangle {
      width: parent.width
      height: Theme.space * 6
      radius: Theme.radiusSurface
      color: Theme.bgBase
      border.width: Theme.borderWidth
      border.color: Password.wrong ? Theme.dangerBright : Theme.accent

      TextInput {
        id: input

        anchors.fill: parent
        anchors.margins: Theme.spaceLoose
        focus: true
        clip: true
        text: Password.text
        echoMode: TextInput.Password
        passwordCharacter: "●"
        color: Password.checking ? Theme.fgMuted : Theme.fgPrimary
        font.family: Theme.mono
        font.pixelSize: Theme.textBody
        verticalAlignment: TextInput.AlignVCenter
        // What is being checked stays as it was sent.
        readOnly: Password.checking
        cursorVisible: true

        onTextEdited: Password.edit(text)
        onAccepted: Password.submit()
        Keys.onEscapePressed: Password.edit("")
        Keys.onPressed: event => {
          if (event.key === Qt.Key_CapsLock)
            CapsLock.refresh();
          event.accepted = false;
        }
      }

      Label {
        anchors.fill: input
        visible: input.text === ""
        text: "Password"
        color: Theme.fgSecondary
        font.pixelSize: Theme.textBody
      }
    }

    // Always there, so that nothing moves when it has something to say.
    Label {
      width: parent.width
      height: Theme.space * 3
      horizontalAlignment: Text.AlignHCenter
      font.pixelSize: Theme.textBody
      color: Password.checking ? Theme.fgPrimary : Password.wrong ? Theme.dangerBright : Theme.warning
      text: Password.checking ? "Checking…" : Password.wrong ? CapsLock.on ? "Wrong password, and Caps Lock is on" : "Wrong password" : CapsLock.on ? "Caps Lock is on" : ""
    }
  }

  Row {
    visible: Power.hasBattery
    spacing: Theme.space

    anchors {
      right: parent.right
      bottom: parent.bottom
      margins: Theme.spaceLoose
    }

    Glyph {
      text: Power.batteryIcon
      color: Theme.fgPrimary
    }

    Label {
      height: parent.height
      text: `${Power.percent}%`
      font.pixelSize: Theme.textBody
    }
  }
}
