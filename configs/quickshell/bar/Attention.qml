import QtQuick
import qs.services
import qs.theme
import qs.widgets

// What needs looking at. Nothing is here when all is well.
Column {
  id: root

  required property string output

  spacing: Theme.spaceHalf

  component AttentionIcon: BarIcon {
    required property string name

    hint: "Click for the system panel, Super+I"
    tone: Theme.warning
    open: Panels.name === "system" && Panels.output === root.output && Panels.origin === name
    onClicked: open ? Panels.close() : Panels.show("system", root.output, false, name)
  }

  AttentionIcon {
    name: "units"
    visible: Units.failed.length > 0
    icon: "\u{F0159}" // close-circle
    number: Units.failed.length
    tone: Theme.dangerBright
    tip: Units.failed.length === 1 ? `${Units.failed[0].name} has failed` : `${Units.failed.length} units have failed`
  }

  AttentionIcon {
    name: "upgrade"
    visible: Upgrade.pending
    icon: Upgrade.state === "reboot" ? "\u{F0709}" : "\u{F03D5}" // restart, package-up
    tone: Theme.accent
    tip: Upgrade.detail
  }

  AttentionIcon {
    name: "cpu"
    visible: Load.cpu.high
    icon: "\u{F0EE0}" // cpu-64-bit
    number: Load.cpu.average
    tip: `Processor at ${Load.cpu.average}% for the last minute`
  }

  AttentionIcon {
    name: "memory"
    visible: Load.memoryShort
    icon: "\u{F035B}" // memory
    number: Load.memory.value
    tip: Load.swap.known ? `Memory ${Load.memory.value}% and swap ${Load.swap.value}% used` : `Memory ${Load.memory.value}% used`
  }

  AttentionIcon {
    name: "disk"
    visible: Load.disk.high
    icon: "\u{F02CA}" // harddisk
    number: Load.disk.value
    tip: `Disk ${Load.disk.value}% used, ${Load.size(Load.diskFree)} free`
  }

  AttentionIcon {
    name: "temperature"
    visible: Load.temperature.high
    icon: "\u{F050F}" // thermometer
    number: Load.temperature.average
    tip: `Processor at ${Load.temperature.average}°C`
  }
}
