import QtQuick
import qs.services
import qs.widgets

Panel {
  panel: "display"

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
      on: NightLight.on
      available: NightLight.available
      onClicked: NightLight.toggle()
    }
  }
}
