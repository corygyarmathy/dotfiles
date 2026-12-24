import QtQuick
import qs.services
import qs.theme
import qs.widgets

Panel {
  panel: "battery"

  Heading {
    visible: Power.hasBattery
    text: `Battery ${Power.percent}%`
  }

  Label {
    visible: Power.hasBattery
    leftPadding: Theme.space
    text: Power.batteryState
  }

  Heading {
    text: "Power profile"
    topPadding: Power.hasBattery ? Theme.space : 0
  }

  List {
    Repeater {
      model: Power.hasProfiles ? Power.profiles : []

      ListRow {
        required property var modelData

        icon: modelData.icon
        label: modelData.label
        selected: modelData.value === Power.profile
        detail: selected ? "In use" : ""
        onClicked: Power.use(modelData.value)
      }
    }

    Label {
      visible: !Power.hasProfiles
      width: parent.width
      padding: Theme.space
      text: "The power profile service is not running"
      color: Theme.fgSecondary
    }
  }
}
