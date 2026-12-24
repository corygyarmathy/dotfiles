pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The brightness of each display: the laptop's own through the backlight, the
// rest over DDC.
Singleton {
  id: root

  readonly property alias displays: variants.instances
  // Connector name to ddcutil's display number, such as "DP-2" to 1.
  property var ddcNumbers: ({})

  function refresh(): void {
    detect.running = true;
  }

  component Display: Scope {
    id: display

    required property var modelData
    readonly property bool internal: modelData.name.startsWith("eDP")
    readonly property string label: internal ? "Laptop" : modelData.model || modelData.name
    readonly property int number: root.ddcNumbers[modelData.name] ?? 0
    readonly property bool available: value >= 0
    property int value: -1
    // The value still to be written. DDC takes a third of a second, so a drag
    // writes the latest value each time the last write finishes.
    property int wanted: -1
    // A change to make once the current value is known.
    property int pending: 0

    function read(): void {
      if (internal)
        reader.exec(["brightnessctl", "--machine-readable", "--class=backlight"]);
      else if (number > 0)
        reader.exec(["ddcutil", "getvcp", "10", "--brief", "--display", `${number}`]);
      else
        value = -1;
    }

    function set(percent: int): void {
      if (!available)
        return;
      // A black screen has no visible way back.
      value = Math.max(1, Math.min(100, percent));
      wanted = value;
      write();
    }

    // From a key. Other programs dim the backlight too, so this asks what the
    // value is first, unless it is the one writing it.
    function step(by: int): void {
      if (writer.running || wanted >= 0) {
        set(value + by);
        return;
      }
      pending += by;
      read();
    }

    function write(): void {
      if (writer.running || wanted < 0)
        return;
      const percent = wanted;
      wanted = -1;
      // Not ddcutil: this also stops the schedule from undoing the change.
      writer.exec(internal ? ["brightnessctl", "--class=backlight", "set", `${percent}%`] : ["ddc-brightness-ctl", "set", "--display", `${number}`, `${percent}`]);
    }

    Process {
      id: reader

      stdout: StdioCollector {
        onStreamFinished: {
          if (!writer.running && display.wanted < 0) {
            // "name,class,20,5%,400" or "VCP 10 C 75 100"
            const match = display.internal ? text.match(/,(\d+)%,/) : text.match(/^VCP 10 C (\d+) 100/m);
            display.value = match ? Number(match[1]) : -1;
          }
          if (display.pending !== 0) {
            const by = display.pending;
            display.pending = 0;
            display.set(display.value + by);
          }
        }
      }
    }

    Process {
      id: writer

      onExited: code => {
        if (display.wanted >= 0)
          display.write();
        else if (code !== 0)
          display.read();
      }
    }
  }

  Variants {
    id: variants

    model: Quickshell.screens

    Display {}
  }

  Process {
    id: detect

    command: ["ddcutil", "detect", "--brief"]
    stdout: StdioCollector {
      onStreamFinished: {
        const numbers = {};
        for (const block of text.split(/\n\s*\n/)) {
          const number = block.match(/^Display (\d+)/m);
          const connector = block.match(/DRM connector:\s*card\d+-(\S+)/);
          if (number && connector)
            numbers[connector[1]] = Number(number[1]);
        }
        root.ddcNumbers = numbers;
        for (const display of root.displays)
          display.read();
      }
    }
  }
}
