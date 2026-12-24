import QtQuick
import qs.services
import qs.theme
import qs.widgets

Panel {
  panel: "network"

  Heading {
    visible: Net.wired !== null
    text: `Wired: connected on ${Net.wired?.name ?? ""}`
  }

  SwitchRow {
    icon: Net.wifiIcon
    label: "Wi-Fi"
    detail: Net.wifiSummary
    on: Net.wifiOn
    available: Net.wifi !== null
    onClicked: Net.toggleWifi()
  }

  WifiList {
    visible: Net.wifiOn && Net.wifi !== null
  }
}
