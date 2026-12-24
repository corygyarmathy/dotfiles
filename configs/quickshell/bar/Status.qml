import QtQuick
import qs.services
import qs.theme
import qs.widgets

// The system group: always there, each icon opening the panel for its subject.
Column {
  id: root

  required property string output

  spacing: Theme.spaceHalf

  function iconFor(panel: string): Item {
    return {
      controls: controls,
      network: network,
      bluetooth: bluetooth,
      // Without a battery there is no icon, but the keybind still works.
      battery: battery.visible ? battery : audio
    }[panel] ?? audio;
  }

  component PanelIcon: BarIcon {
    required property string panel

    open: Panels.name === panel && Panels.output === root.output
    onClicked: Panels.toggle(panel, root.output, false)
  }

  PanelIcon {
    id: controls

    panel: "controls"
    icon: "\u{F062E}" // tune
    tip: "Controls"
    hint: "Brightness and modes, Super+Shift+S"
  }

  PanelIcon {
    id: network

    panel: "network"
    icon: Net.icon
    tone: Net.wired || Net.network ? Theme.fgSecondary : Theme.fgMuted
    tip: Net.wired ? "Wired" : Net.network ? `${Net.network.name}, ${Net.percent(Net.network.signalStrength)}%` : `Wi-Fi: ${Net.wifiSummary}`
    hint: "Super+Shift+W"
  }

  PanelIcon {
    id: bluetooth

    panel: "bluetooth"
    icon: Blue.icon
    tone: Blue.on ? Theme.fgSecondary : Theme.fgMuted
    tip: `Bluetooth: ${Blue.summary}`
    hint: "Super+Shift+B"
  }

  PanelIcon {
    id: audio

    panel: "audio"
    icon: Audio.icon
    tone: Audio.muted ? Theme.fgMuted : Theme.fgSecondary
    tip: `${Audio.label(Audio.sink)}, ${Audio.muted ? "muted" : `${Audio.volume}%`}`
    hint: "Scroll to change, Super+Shift+A"
    onScrolled: up => Audio.setVolume(Audio.volume + (up ? 5 : -5))
  }

  PanelIcon {
    id: battery

    visible: Power.hasBattery
    panel: "battery"
    icon: Power.batteryIcon
    number: Power.percent
    tone: Power.charging || Power.full ? Theme.fgSecondary : Power.percent < 15 ? Theme.dangerBright : Power.percent < 30 ? Theme.warning : Theme.fgSecondary
    tip: `Battery ${Power.percent}%, ${Power.batteryState}`
    hint: "Super+Shift+E"
  }
}
