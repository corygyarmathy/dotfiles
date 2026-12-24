import QtQuick
import qs.services
import qs.theme
import qs.widgets

// What is going on now. Each icon is there only while it is true.
Column {
  id: root

  required property string output

  spacing: Theme.spaceHalf

  BarIcon {
    visible: Media.player !== null
    icon: Media.playing ? "\u{F075A}" : "\u{F040A}" // music, play
    tip: Media.title
    hint: `Click to ${Media.playing ? "pause" : "resume"}, right-click for next, middle-click for previous`
    onClicked: Media.toggle()
    onOtherClicked: button => button === Qt.RightButton ? Media.next() : Media.previous()
  }

  BarIcon {
    visible: Capture.microphone.length > 0
    icon: "\u{F036C}" // microphone
    tone: Theme.warning
    tip: `Microphone in use: ${Capture.microphone.join(", ")}`
    hint: "Click for the audio panel"
    onClicked: Panels.toggle("audio", root.output, false)
  }

  BarIcon {
    visible: Capture.screen.length > 0
    icon: "\u{F1483}" // monitor-share
    tone: Theme.warning
    tip: `Screen shared with ${Capture.screen.join(", ")}`
    hint: "Stop it from that application"
  }

  BarIcon {
    visible: Modes.night.on
    icon: "\u{F0594}" // weather-night
    tone: Theme.accent
    tip: "Night light is on"
    hint: "Click to turn it off"
    onClicked: Modes.night.toggle()
  }

  BarIcon {
    visible: Audio.micMuted
    icon: "\u{F036D}" // microphone-off
    tone: Theme.accent
    tip: "Microphone is muted"
    hint: "Click to turn it on"
    onClicked: Audio.toggleMic()
  }
}
