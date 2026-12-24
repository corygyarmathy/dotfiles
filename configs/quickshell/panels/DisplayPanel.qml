import QtQuick
import qs.services
import qs.widgets

Panel {
  panel: "display"

  // Nothing announces a change to this, so ask while it is being looked at.
  Timer {
    interval: 5000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: Modes.night.refresh()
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
  }
}
