import QtQuick
import qs.services
import qs.widgets

// The settings that have no icon of their own on the bar.
Panel {
  panel: "controls"

  // Nothing announces changes to these, so ask while they are being looked at.
  Timer {
    interval: 5000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: Modes.refresh()
  }

  Component.onCompleted: Brightness.refresh()

  Heading {
    visible: Brightness.displays.some(d => d.available)
    text: "Brightness"
  }

  Repeater {
    model: Brightness.displays

    PercentSlider {
      required property var modelData

      // A display that cannot be dimmed from here has nothing to offer.
      visible: available
      icon: "\u{F00DF}" // brightness-6
      label: modelData.label
      value: modelData.value
      available: modelData.available
      onMoved: percent => modelData.set(percent)
    }
  }

  List {
    SwitchRow {
      icon: "\u{F0594}" // weather-night
      label: "Night light"
      on: Modes.night.on
      available: Modes.night.available
      onClicked: Modes.night.toggle()
    }

    SwitchRow {
      icon: "\u{F0176}" // coffee
      label: "Stay awake"
      on: Modes.stayAwake
      onClicked: Modes.stayAwake = !Modes.stayAwake
    }

    SwitchRow {
      icon: "\u{F009B}" // bell-off
      label: "Do not disturb"
      on: Modes.doNotDisturb.on
      available: Modes.doNotDisturb.available
      onClicked: Modes.doNotDisturb.toggle()
    }
  }
}
