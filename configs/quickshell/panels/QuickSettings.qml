import QtQuick
import Quickshell
import qs.services
import qs.theme
import qs.widgets

Panel {
  id: root

  contentWidth: Theme.space * 44

  component TileRow: Row {
    width: parent?.width ?? 0
    spacing: Theme.space
  }

  // The list of whichever tile in the row above is expanded.
  component Expansion: Loader {
    required property var lists

    width: parent?.width ?? 0
    active: Panels.section in lists
    visible: active
    sourceComponent: lists[Panels.section] ?? null
  }

  // Nothing announces changes to these, so ask while they are being looked at.
  Timer {
    interval: 5000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: Modes.refresh()
  }

  Component.onCompleted: Brightness.refresh()

  Label {
    text: "Quick settings"
    color: Theme.fgSecondary
    font.bold: true
  }

  TileRow {
    Tile {
      icon: Net.wifiIcon
      label: "Wi-Fi"
      detail: Net.wifiSummary
      on: Net.wifiOn
      available: Net.wifi !== null
      section: "wifi"
      onToggled: Net.toggleWifi()
    }

    Tile {
      icon: Blue.icon
      label: "Bluetooth"
      detail: Blue.summary
      on: Blue.on
      available: Blue.adapter !== null
      section: "bluetooth"
      onToggled: Blue.toggle()
    }
  }

  Expansion {
    lists: ({
        wifi: wifiList,
        bluetooth: bluetoothList
      })
  }

  TileRow {
    Tile {
      icon: Audio.icon
      label: "Output"
      detail: Audio.muted ? "Muted" : Audio.label(Audio.sink)
      on: !Audio.muted
      available: Audio.sink !== null
      section: "audio"
      onToggled: Audio.toggleMute()
    }

    Tile {
      icon: Audio.micMuted ? "\u{F036D}" : "\u{F036C}"
      label: "Microphone"
      detail: Audio.micMuted ? "Muted" : Audio.label(Audio.source)
      on: !Audio.micMuted
      available: Audio.source !== null
      section: "microphone"
      onToggled: Audio.toggleMic()
    }
  }

  Expansion {
    lists: ({
        audio: outputList,
        microphone: microphoneList
      })
  }

  TileRow {
    Tile {
      icon: "\u{F009B}" // bell-off
      label: "Do not disturb"
      detail: on ? "On" : "Off"
      on: Modes.doNotDisturb.on
      available: Modes.doNotDisturb.available
      onToggled: Modes.doNotDisturb.toggle()
    }

    Tile {
      icon: "\u{F0176}" // coffee
      label: "Stay awake"
      detail: on ? "On" : "Off"
      on: Modes.stayAwake
      onToggled: Modes.stayAwake = !Modes.stayAwake
    }
  }

  TileRow {
    Tile {
      icon: "\u{F0594}" // weather-night
      label: "Night light"
      detail: on ? "On" : "Off"
      on: Modes.night.on
      available: Modes.night.available
      onToggled: Modes.night.toggle()
    }

    // Three states and not two, so the tile opens the choice as well.
    Tile {
      icon: Power.current.icon
      label: "Power profile"
      detail: Power.current.label
      available: Power.hasProfiles
      section: "power"
      onToggled: Panels.section = expanded ? "" : section
    }
  }

  Expansion {
    lists: ({
        power: powerList
      })
  }

  Item {
    width: 1
    height: Theme.space
  }

  PercentSlider {
    icon: Audio.icon
    label: "Volume"
    value: Audio.volume
    available: Audio.sink !== null
    iconPressable: true
    onIconClicked: Audio.toggleMute()
    onMoved: percent => Audio.setVolume(percent)
  }

  Repeater {
    model: Brightness.displays

    PercentSlider {
      required property var modelData

      // A display that cannot be dimmed from here has nothing to offer.
      visible: available
      icon: "\u{F00DF}" // brightness-6
      label: modelData.label
      value: modelData.value
      available: modelData.available
      onMoved: percent => modelData.set(percent)
    }
  }

  Component {
    id: wifiList

    WifiList {}
  }

  Component {
    id: bluetoothList

    BluetoothList {}
  }

  Component {
    id: outputList

    AudioList {
      nodes: Audio.sinks
      current: Audio.sink
    }
  }

  Component {
    id: microphoneList

    AudioList {
      nodes: Audio.sources
      current: Audio.source
    }
  }

  Component {
    id: powerList

    List {
      Repeater {
        model: Power.hasProfiles ? Power.profiles : []

        ListRow {
          required property var modelData

          icon: modelData.icon
          label: modelData.label
          selected: modelData.value === Power.profile
          detail: selected ? "In use" : ""
          onClicked: Power.use(modelData.value)
        }
      }

      Label {
        visible: !Power.hasProfiles
        width: parent.width
        padding: Theme.space
        text: "The power profile service is not running"
        color: Theme.fgSecondary
      }
    }
  }
}
