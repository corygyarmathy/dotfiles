pragma Singleton

import QtQuick
import Quickshell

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

  function toggleMute(): void {
    Audio.toggleMute();
    show("volume");
  }

  function toggleMicrophone(): void {
    Audio.toggleMic();
    show("microphone");
  }

  Timer {
    id: timer

    interval: 1500
    onTriggered: root.subject = ""
  }
}
