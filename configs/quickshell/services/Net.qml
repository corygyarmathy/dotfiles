pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Networking

Singleton {
  id: root

  readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
  readonly property var wired: Networking.devices.values.find(d => d.type === DeviceType.Wired && d.connected) ?? null
  readonly property var network: wifi?.networks.values.find(n => n.connected) ?? null
  readonly property bool wifiOn: Networking.wifiEnabled && Networking.wifiHardwareEnabled

  readonly property string wifiSummary: !wifi ? "No adapter" : !Networking.wifiHardwareEnabled ? "Blocked" : !wifiOn ? "Off" : network ? network.name : "Not connected"
  readonly property string icon: wired ? "\u{F0200}" : wifiIcon // ethernet
  readonly property string wifiIcon: !wifiOn ? "\u{F092D}" : network ? strengthIcon(network.signalStrength) : "\u{F092F}"

  function percent(strength: real): int {
    return Math.round(strength * 100);
  }

  // 1 to 4 bars.
  function bars(strength: real): int {
    return strength > 0.7 ? 4 : strength > 0.5 ? 3 : strength > 0.3 ? 2 : 1;
  }

  function strengthIcon(strength: real): string {
    return ["\u{F091F}", "\u{F0922}", "\u{F0925}", "\u{F0928}"][bars(strength) - 1];
  }

  function toggleWifi(): void {
    Networking.wifiEnabled = !Networking.wifiEnabled;
  }
}
