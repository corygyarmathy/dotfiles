import QtQuick
import qs.services
import qs.widgets

Panel {
  panel: "bluetooth"

  SwitchRow {
    icon: Blue.icon
    label: "Bluetooth"
    detail: Blue.summary
    on: Blue.on
    available: Blue.adapter !== null
    onClicked: Blue.toggle()
  }

  BluetoothList {
    visible: Blue.on
  }
}
