import QtQuick
import Quickshell
import qs.services
import qs.theme
import qs.widgets

Panel {
  panel: "system"
  contentWidth: Theme.space * 56

  Component.onCompleted: {
    Units.refresh();
    Upgrade.refresh();
  }

  Heading {
    text: Units.failed.length === 0 ? "No failed units" : Units.failed.length === 1 ? "1 failed unit" : `${Units.failed.length} failed units`
  }

  UnitList {
    visible: Units.failed.length > 0
  }

  Heading {
    visible: Upgrade.state !== ""
    topPadding: Theme.space
    text: "System update"
  }

  Label {
    visible: Upgrade.state !== ""
    width: parent.width
    leftPadding: Theme.space
    wrapMode: Text.Wrap
    text: Upgrade.detail
    color: Upgrade.state === "failed" ? Theme.dangerBright : Theme.fgPrimary
  }

  Row {
    visible: Upgrade.state !== ""
    spacing: Theme.space
    leftPadding: Theme.space

    TextButton {
      visible: Upgrade.ready
      text: "Apply now"
      onClicked: Upgrade.apply()
    }

    TextButton {
      visible: !Upgrade.busy
      text: "Check for updates"
      onClicked: Upgrade.check()
    }

    TextButton {
      text: "Log"
      onClicked: {
        Upgrade.log();
        Panels.close();
      }
    }
  }

  Heading {
    topPadding: Theme.space
    text: "Load"
  }

  Meter {
    icon: "\u{F0EE0}" // cpu-64-bit
    label: "Processor"
    reading: Load.cpu
  }

  Meter {
    icon: "\u{F050F}" // thermometer
    label: "Temperature"
    reading: Load.temperature
    unit: "°C"
  }

  Meter {
    icon: "\u{F035B}" // memory
    label: "Memory"
    reading: Load.memory
    detail: `${Load.size(Load.memoryFree)} free`
  }

  Meter {
    visible: Load.swap.known
    icon: "\u{F04E1}" // swap-horizontal
    label: "Swap"
    reading: Load.swap
    detail: `${Load.size(Load.swapFree)} free`
  }

  Meter {
    icon: "\u{F02CA}" // harddisk
    label: "Disk"
    reading: Load.disk
    detail: `${Load.size(Load.diskFree)} free`
  }

  ProcessList {}
}
