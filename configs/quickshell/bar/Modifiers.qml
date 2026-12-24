import QtQuick
import qs.services
import qs.theme

// The modifier keys, each always in its own place and colour.
Grid {
  columns: 2

  Repeater {
    model: [
      {
        key: "super",
        letter: "M",
        colour: Theme.secondary
      },
      {
        key: "alt",
        letter: "A",
        colour: Theme.warning
      },
      {
        key: "ctrl",
        letter: "C",
        colour: Theme.accent
      },
      {
        key: "shift",
        letter: "S",
        colour: Theme.dangerBright
      }
    ]

    Text {
      required property var modelData
      readonly property bool held: Held.keys.includes(modelData.key)

      width: Theme.spaceLoose
      height: Theme.spaceLoose
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      text: modelData.letter
      color: held ? modelData.colour : Theme.fgDisabled
      font.family: Theme.mono
      font.pixelSize: Theme.textBody
      font.bold: held
    }
  }
}
