import QtQuick
import Quickshell
import qs.services
import qs.theme
import qs.widgets

Panel {
  panel: "audio"

  Heading {
    text: "Sound"
  }

  PercentSlider {
    icon: Audio.icon
    label: Audio.muted ? "Muted" : "Volume"
    value: Audio.volume
    available: Audio.sink !== null
    iconPressable: true
    onIconClicked: Audio.toggleMute()
    onMoved: percent => Audio.setVolume(percent)
  }

  AudioList {
    nodes: Audio.sinks
    current: Audio.sink
  }

  SwitchRow {
    icon: Audio.micMuted ? "\u{F036D}" : "\u{F036C}"
    label: "Microphone"
    detail: Audio.micMuted ? "Muted" : ""
    on: !Audio.micMuted
    available: Audio.source !== null
    onClicked: Audio.toggleMic()
  }

  AudioList {
    primary: false
    nodes: Audio.sources
    current: Audio.source
  }

  ListRow {
    icon: "\u{F066A}" // tune-vertical
    label: "Open the mixer"
    onClicked: {
      Quickshell.execDetached(["pavucontrol"]);
      Panels.close();
    }
  }
}
