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
      system: system,
      display: display,
      network: network,
      bluetooth: bluetooth,
      // Without a battery there is no icon, but the keybind still works.
      battery: battery.visible ? battery : audio
    }[panel] ?? audio;
  }

  component PanelIcon: BarIcon {
    required property string panel

    open: Panels.name === panel && Panels.output === root.output && Panels.origin === ""
    onClicked: Panels.toggle(panel, root.output, false)
  }

  // These two are switches and not panels. They stay on the bar when off, so
  // that one click is enough, and change shape as well as colour when on, so
  // that neither is left on unnoticed.
  BarIcon {
    icon: Modes.doNotDisturb ? "\u{F009B}" : "\u{F009A}" // bell-off, bell
    tone: Modes.doNotDisturb ? Theme.accent : Theme.fgSecondary
    tip: `Do not disturb: ${Modes.doNotDisturb ? "on, notifications are held back" : "off"}`
    hint: "Click to toggle, Super+N"
    onClicked: Modes.doNotDisturb = !Modes.doNotDisturb
  }

  BarIcon {
    icon: Modes.stayAwake ? "\u{F0176}" : "\u{F06CA}" // coffee, coffee-outline
    tone: Modes.stayAwake ? Theme.accent : Theme.fgSecondary
    tip: `Stay awake: ${Modes.stayAwake ? "on, the screen will not lock or sleep by itself" : "off"}`
    hint: "Click to toggle"
    onClicked: Modes.stayAwake = !Modes.stayAwake
  }

  // The way into the panel and not a reading, so it never changes.
  PanelIcon {
    id: system

    panel: "system"
    icon: "\u{F061A}" // chip
    tip: "System"
    hint: "Failed units, updates and load, Super+I"
  }

  PanelIcon {
    id: display

    panel: "display"
    icon: "\u{F00DF}" // brightness-6
    tip: "Display"
    hint: "Brightness and night light, Super+Shift+S"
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
