import QtQuick
import Quickshell
import Quickshell.Networking
import qs.services
import qs.theme
import qs.widgets

List {
  id: root

  // The network whose password is being asked for.
  property var asking: null
  property string problem: ""

  function takesPassword(network: var): bool {
    return [WifiSecurityType.WpaPsk, WifiSecurityType.Wpa2Psk, WifiSecurityType.Sae].includes(network.security);
  }

  function isOpen(network: var): bool {
    return [WifiSecurityType.Open, WifiSecurityType.Owe].includes(network.security);
  }

  function choose(network: var): void {
    problem = "";
    asking = null;
    if (network.connected)
      network.disconnect();
    else if (network.known || isOpen(network))
      network.connect();
    else if (takesPassword(network))
      asking = network;
    else
      problem = `${network.name} cannot be joined from here. Set it up with nmtui.`;
  }

  // Connected, then saved, then strongest. By bars and not by exact signal, so
  // that rows do not trade places while being aimed at.
  function compare(a: var, b: var): int {
    return b.connected - a.connected || b.known - a.known || Net.bars(b.signalStrength) - Net.bars(a.signalStrength) || a.name.localeCompare(b.name);
  }

  // Scanning costs power, so only while the list is open.
  Binding {
    when: Net.wifi !== null
    target: Net.wifi
    property: "scannerEnabled"
    value: true
    restoreMode: Binding.RestoreNone
  }

  Component.onDestruction: {
    if (Net.wifi)
      Net.wifi.scannerEnabled = false;
  }

  Repeater {
    model: ScriptModel {
      values: Net.wifiOn && Net.wifi ? Net.wifi.networks.values.filter(n => n.name !== "").sort(root.compare) : []
    }

    ListRow {
      id: row

      required property var modelData

      icon: Net.strengthIcon(modelData.signalStrength)
      label: modelData.name
      selected: modelData.connected
      detail: modelData.state === ConnectionState.Connecting ? "Connecting…" : modelData.connected ? "Connected" : modelData.known ? "Saved" : root.isOpen(modelData) ? "Open" : ""
      onClicked: root.choose(modelData)

      Connections {
        target: row.modelData

        function onConnectionFailed(reason: int): void {
          const network = row.modelData;
          if (reason === ConnectionFailReason.NoSecrets && root.takesPassword(network)) {
            root.problem = `${network.name} did not accept the password.`;
            root.asking = network;
          } else {
            root.problem = `Could not connect to ${network.name}: ${ConnectionFailReason.toString(reason)}.`;
          }
        }
      }
    }
  }

  Label {
    visible: !Net.wifiOn || root.problem !== "" || !Net.wifi?.networks.values.length
    width: parent.width
    padding: Theme.space
    wrapMode: Text.Wrap
    text: root.problem || (Net.wifi && Net.wifiOn ? "Looking for networks…" : `Wi-Fi: ${Net.wifiSummary}`)
    color: root.problem ? Theme.dangerBright : Theme.fgSecondary
  }

  Rectangle {
    visible: root.asking !== null
    width: parent.width
    height: Theme.space * 4
    radius: Theme.radiusChip
    color: Theme.bgOverlay
    border.width: Theme.borderWidth
    border.color: password.activeFocus ? Theme.accent : Theme.border

    onVisibleChanged: {
      password.clear();
      if (visible)
        password.forceActiveFocus();
    }

    Label {
      visible: password.text === ""
      anchors.fill: password
      text: `Password for ${root.asking?.name ?? ""}`
      color: Theme.fgSecondary
    }

    TextInput {
      id: password

      anchors.fill: parent
      anchors.leftMargin: Theme.space
      anchors.rightMargin: Theme.space
      activeFocusOnTab: parent.visible
      clip: true
      color: Theme.fgPrimary
      echoMode: TextInput.Password
      font.family: Theme.sans
      font.pixelSize: Theme.textDetail
      verticalAlignment: TextInput.AlignVCenter

      onAccepted: {
        const network = root.asking;
        // The shortest password WPA allows.
        if (!network || text.length < 8)
          return;
        root.problem = "";
        network.connectWithPsk(text);
        root.asking = null;
      }
    }
  }
}
