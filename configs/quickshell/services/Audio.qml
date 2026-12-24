pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

Singleton {
  id: root

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property var sinks: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)
  readonly property var sources: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream)

  readonly property int volume: Math.round((sink?.audio?.volume ?? 0) * 100)
  readonly property bool muted: sink?.audio?.muted ?? false
  readonly property bool micMuted: source?.audio?.muted ?? false
  readonly property string icon: muted ? "\u{F0581}" : volume > 66 ? "\u{F057E}" : volume > 33 ? "\u{F0580}" : "\u{F057F}"

  function label(node: var): string {
    return node ? node.description || node.nickname || node.name : "None";
  }

  function nodeIcon(node: var): string {
    if (/bluez/.test(node.name))
      return "\u{F02CB}"; // headphones
    if (!node.isSink)
      return "\u{F036C}"; // microphone
    return /hdmi/i.test(node.name) ? "\u{F0379}" : "\u{F04C3}"; // monitor, speaker
  }

  function setVolume(percent: int): void {
    if (sink?.audio) {
      sink.audio.muted = false;
      sink.audio.volume = Math.max(0, Math.min(100, percent)) / 100;
    }
  }

  function toggleMute(): void {
    if (sink?.audio)
      sink.audio.muted = !sink.audio.muted;
  }

  function toggleMic(): void {
    if (source?.audio)
      source.audio.muted = !source.audio.muted;
  }

  function use(node: var): void {
    if (node.isSink)
      Pipewire.preferredDefaultAudioSink = node;
    else
      Pipewire.preferredDefaultAudioSource = node;
  }

  // A node's volume is only readable while something tracks it.
  PwObjectTracker {
    objects: [root.sink, root.source]
  }
}
