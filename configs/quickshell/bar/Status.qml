import QtQuick
import qs.services
import qs.theme
import qs.widgets

// The system group: always there, each icon opening its part of quick settings.
Column {
  id: root

  required property string output

  spacing: Theme.spaceHalf

  function iconFor(section: string): Item {
    return {
      wifi: network,
      bluetooth: bluetooth,
      power: battery.visible ? battery : audio
    }[section] ?? audio;
  }

  component SectionIcon: BarIcon {
    required property string section

    open: Panels.name === "quicksettings" && Panels.output === root.output && Panels.anchor === section
    onClicked: Panels.toggle("quicksettings", section, root.output, false)
  }

  SectionIcon {
    id: network

    section: "wifi"
    icon: Net.icon
    tone: Net.wired || Net.network ? Theme.fgSecondary : Theme.fgMuted
    tip: Net.wired ? "Wired" : Net.network ? `${Net.network.name}, ${Net.percent(Net.network.signalStrength)}%` : `Wi-Fi: ${Net.wifiSummary}`
    hint: "Super+Shift+W"
  }

  SectionIcon {
    id: bluetooth

    section: "bluetooth"
    icon: Blue.icon
    tone: Blue.on ? Theme.fgSecondary : Theme.fgMuted
    tip: `Bluetooth: ${Blue.summary}`
    hint: "Super+Shift+B"
  }

  SectionIcon {
    id: audio

    section: "audio"
    icon: Audio.icon
    tone: Audio.muted ? Theme.fgMuted : Theme.fgSecondary
    tip: `${Audio.label(Audio.sink)}, ${Audio.muted ? "muted" : `${Audio.volume}%`}`
    hint: "Scroll to change, Super+Shift+A"
    onScrolled: up => Audio.setVolume(Audio.volume + (up ? 5 : -5))
  }

  SectionIcon {
    id: battery

    visible: Power.hasBattery
    section: "power"
    icon: Power.batteryIcon
    number: Power.percent
    tone: Power.charging || Power.full ? Theme.fgSecondary : Power.percent < 15 ? Theme.dangerBright : Power.percent < 30 ? Theme.warning : Theme.fgSecondary
    tip: `Battery ${Power.percent}%`
    hint: Power.batteryState
  }
}
