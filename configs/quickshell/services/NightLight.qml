pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The night light, which sunsetr runs on the sun's schedule. Switching it by
// hand selects one of the presets in modules/home/desktop/sunsetr.nix.
Singleton {
  id: root

  // The last state sunsetr reported, or null while it is not running.
  property var state: null
  readonly property bool available: state !== null
  readonly property bool on: available && (preset === "default" ? state.period !== "day" : preset === "warm")

  readonly property string preset: state?.active_preset ?? "default"
  // The schedule has reached what was chosen by hand. Going back to it now
  // changes nothing on screen, and not going back would leave the night light
  // on or off for good.
  readonly property bool caughtUp: (preset === "neutral" && state.period === "day") || (preset === "warm" && state.period === "night")

  onCaughtUpChanged: if (caughtUp)
    select("default")

  function toggle(): void {
    select(on ? "neutral" : "warm");
  }

  function select(name: string): void {
    writer.exec(["sunsetr", "preset", name]);
  }

  Process {
    id: reader

    running: true
    command: ["sunsetr", "status", "--json", "--follow"]
    stdout: SplitParser {
      onRead: line => {
        let event;
        try {
          event = JSON.parse(line);
        } catch (e) {
          // Without sunsetr running, it says so in words.
          return;
        }
        // Sent on connecting and after every change.
        if (event.event_type === "state_applied")
          root.state = event;
      }
    }
    onExited: {
      root.state = null;
      retry.start();
    }
  }

  Timer {
    id: retry

    interval: 10000
    onTriggered: reader.running = true
  }

  Process {
    id: writer
  }
}
