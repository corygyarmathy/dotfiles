import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.panels
import qs.services
import qs.theme
import qs.widgets

PanelWindow {
  id: bar

  required property var modelData
  readonly property bool onRight: OuterEdge.isRight(screen)

  screen: modelData
  implicitWidth: Theme.bar
  color: Theme.bgBase

  anchors {
    left: !bar.onRight
    right: bar.onRight
    top: true
    bottom: true
  }

  Workspaces {
    id: navigation

    output: bar.screen?.name ?? ""

    anchors {
      top: parent.top
      topMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }

  Attention {
    id: attention

    output: bar.screen?.name ?? ""

    anchors {
      top: navigation.bottom
      topMargin: height > 0 ? Theme.spaceLoose : 0
      horizontalCenter: parent.horizontalCenter
    }
  }

  Tray {
    id: tray

    // What is left once the groups that are never dropped have their space.
    // The modifiers always count, or holding one could fold it.
    availableHeight: status.y - (attention.y + attention.height) - modifiers.height - active.height - 4 * Theme.spaceLoose

    anchors {
      bottom: status.top
      bottomMargin: Theme.spaceLoose
      horizontalCenter: parent.horizontalCenter
    }
  }

  Active {
    id: active

    output: bar.screen?.name ?? ""

    anchors {
      bottom: tray.top
      bottomMargin: tray.count > 0 ? Theme.spaceLoose : 0
      horizontalCenter: parent.horizontalCenter
    }
  }

  Modifiers {
    id: modifiers

    visible: Held.any

    anchors {
      bottom: active.top
      bottomMargin: active.height > 0 ? Theme.spaceLoose : 0
      horizontalCenter: parent.horizontalCenter
    }
  }

  Status {
    id: status

    output: bar.screen?.name ?? ""

    anchors {
      bottom: clock.top
      bottomMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }

  Clock {
    id: clock

    output: bar.screen?.name ?? ""

    anchors {
      bottom: power.top
      bottomMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }

  BarIcon {
    id: power

    icon: "\u{F0425}" // power
    tip: "Lock, suspend or power off"
    hint: "Super+Escape"
    open: Panels.name === "session" && Panels.output === bar.screen?.name
    onClicked: Panels.toggle("session", bar.screen?.name ?? "", false)

    anchors {
      bottom: parent.bottom
      bottomMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }

  IdleInhibitor {
    window: bar
    enabled: Modes.stayAwake
  }

  component PanelLoader: LazyLoader {
    required property string panel

    active: Panels.name === panel && Panels.output === bar.screen?.name
  }

  PanelLoader {
    panel: "network"

    NetworkPanel {
      host: bar
      icon: status.iconFor("network")
    }
  }

  PanelLoader {
    panel: "bluetooth"

    BluetoothPanel {
      host: bar
      icon: status.iconFor("bluetooth")
    }
  }

  PanelLoader {
    panel: "audio"

    AudioPanel {
      host: bar
      icon: status.iconFor("audio")
    }
  }

  PanelLoader {
    panel: "battery"

    BatteryPanel {
      host: bar
      icon: status.iconFor("battery")
    }
  }

  PanelLoader {
    panel: "display"

    DisplayPanel {
      host: bar
      icon: status.iconFor("display")
    }
  }

  PanelLoader {
    panel: "calendar"

    CalendarPanel {
      host: bar
      icon: clock
    }
  }

  PanelLoader {
    panel: "system"

    SystemPanel {
      host: bar
      // The group and not the icon, which goes away with what it reported.
      icon: Panels.origin ? attention : status.iconFor("system")
    }
  }

  PanelLoader {
    panel: "session"

    SessionPanel {
      host: bar
      icon: power
    }
  }

  LazyLoader {
    active: Osd.subject !== "" && Osd.output === bar.screen?.name

    OsdWindow {
      host: bar
      icon: status.iconFor("audio")
    }
  }

  // When the shell starts and when a monitor is plugged in, so that the sliders
  // are ready before their panel is opened.
  Component.onCompleted: Brightness.refresh()

  // Or the panel would come back with the monitor.
  Component.onDestruction: {
    if (Panels.output === bar.modelData?.name)
      Panels.close();
  }
}
