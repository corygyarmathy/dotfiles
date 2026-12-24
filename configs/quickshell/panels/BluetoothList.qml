import QtQuick
import Quickshell
import Quickshell.Bluetooth
import qs.services
import qs.theme
import qs.widgets

List {
  id: root

  Repeater {
    model: ScriptModel {
      values: Blue.on ? [...Blue.paired].sort((a, b) => b.connected - a.connected || a.name.localeCompare(b.name)) : []
    }

    ListRow {
      required property var modelData

      icon: Blue.deviceIcon(modelData)
      label: modelData.name
      selected: modelData.connected
      detail: {
        if (modelData.state === BluetoothDeviceState.Connecting)
          return "Connecting…";
        if (!modelData.connected)
          return "Paired";
        return modelData.batteryAvailable ? `Connected, ${Math.round(modelData.battery * 100)}%` : "Connected";
      }
      onClicked: modelData.connected ? modelData.disconnect() : modelData.connect()
    }
  }

  // Pairing can need a PIN and an agent to ask for it, which is blueman's job.
  ListRow {
    visible: Blue.on
    icon: "\u{F0415}" // plus
    label: "Pair a new device"
    onClicked: {
      Quickshell.execDetached(["blueman-manager"]);
      Panels.close();
    }
  }

  Label {
    visible: !Blue.on
    width: parent.width
    padding: Theme.space
    text: `Bluetooth: ${Blue.summary}`
    color: Theme.fgSecondary
  }
}
