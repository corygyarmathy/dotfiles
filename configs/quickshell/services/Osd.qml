pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The volume and brightness keys, and what is shown when one is pressed.
Singleton {
  id: root

  // "volume", "microphone", "brightness", or nothing.
  property string subject: ""
  property string output: ""

  readonly property var laptop: Brightness.displays.find(d => d.internal) ?? null

  function show(subject: string): void {
    // An open panel already shows it.
    if (Panels.name === (subject === "brightness" ? "display" : "audio"))
      return;
    root.output = Panels.focusedOutput();
    root.subject = subject;
    timer.restart();
  }

  function changeVolume(by: int): void {
    Audio.setVolume(Audio.volume + by);
    show("volume");
  }

  function changeBrightness(by: int): void {
    if (!laptop)
      return;
    laptop.step(by);
    show("brightness");
  }

  Timer {
    id: timer

    interval: 1500
    onTriggered: root.subject = ""
  }

  IpcHandler {
    target: "keys"

    function volumeUp(): void {
      root.changeVolume(5);
    }

    function volumeDown(): void {
      root.changeVolume(-5);
    }

    function mute(): void {
      Audio.toggleMute();
      root.show("volume");
    }

    function muteMicrophone(): void {
      Audio.toggleMic();
      root.show("microphone");
    }

    function brightnessUp(): void {
      root.changeBrightness(5);
    }

    function brightnessDown(): void {
      root.changeBrightness(-5);
    }
  }
}
