import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.theme
import qs.widgets

// Beside the audio icon, for volume and brightness alike. It takes no input.
PanelWindow {
  id: root

  required property var host
  required property Item icon

  readonly property int value: Osd.subject === "brightness" ? Osd.laptop?.value ?? 0 : Audio.volume
  readonly property bool muted: Osd.subject === "volume" && Audio.muted

  screen: host.screen
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "quickshell:osd"
  // Above a fullscreen window, which covers the bar.
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  mask: Region {}
  implicitWidth: Theme.space * 32
  implicitHeight: Theme.space * 6

  anchors {
    left: !root.host.onRight
    right: root.host.onRight
    top: true
  }

  margins {
    left: Theme.bar + Theme.space
    right: Theme.bar + Theme.space
    top: root.icon.mapToItem(null, 0, root.icon.height / 2).y - root.implicitHeight / 2
  }

  Rectangle {
    anchors.fill: parent
    radius: Theme.radiusSurface
    color: Theme.bgBase
    border.width: Theme.borderWidth
    border.color: Theme.border

    Glyph {
      id: glyph

      x: Theme.spaceLoose
      width: Theme.space * 3
      anchors.verticalCenter: parent.verticalCenter
      text: Osd.subject === "brightness" ? "\u{F00DF}" : Osd.subject === "volume" ? Audio.icon : Audio.micMuted ? "\u{F036D}" : "\u{F036C}"
    }

    Label {
      visible: Osd.subject === "microphone"
      anchors.left: glyph.right
      anchors.leftMargin: Theme.space
      anchors.verticalCenter: parent.verticalCenter
      text: Audio.micMuted ? "Microphone muted" : "Microphone on"
      font.bold: true
    }

    Rectangle {
      visible: Osd.subject !== "microphone"
      height: Theme.space
      radius: height / 2
      color: Theme.bgRaised

      anchors {
        left: glyph.right
        leftMargin: Theme.space
        right: number.left
        rightMargin: Theme.space
        verticalCenter: parent.verticalCenter
      }

      Rectangle {
        width: parent.width * Math.max(0, Math.min(100, root.value)) / 100
        height: parent.height
        radius: parent.radius
        color: root.muted ? Theme.fgMuted : Theme.accent
      }
    }

    Label {
      id: number

      visible: Osd.subject !== "microphone"
      width: Theme.space * 5
      horizontalAlignment: Text.AlignRight
      text: root.muted ? "Muted" : Math.max(0, root.value)
      font.bold: true

      anchors {
        right: parent.right
        rightMargin: Theme.spaceLoose
        verticalCenter: parent.verticalCenter
      }
    }
  }
}
