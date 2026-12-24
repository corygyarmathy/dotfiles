pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// What is recording the microphone or the screen right now.
Singleton {
  id: root

  // Hex keeps the microphone open while idle so that dictation starts at once.
  // It would leave the icon on for good, and so hide a call.
  readonly property var ignored: ["hex", "cava"]

  readonly property var links: Pipewire.linkGroups.values.filter(l => l.source && l.target)
  readonly property var microphone: names(links.filter(l => l.source.type === PwNodeType.AudioSource && l.target.isStream && l.state === PwLinkState.Active && !ignored.includes(l.target.name)))
  readonly property var screen: names(links.filter(l => l.source.name.startsWith("xdg-desktop-portal")))

  function names(links: var): var {
    return [...new Set(links.map(l => l.target.properties["application.name"] || l.target.description || l.target.name))];
  }

  // A link's state and a node's properties are only readable while tracked.
  PwObjectTracker {
    objects: [...root.links, ...root.links.map(l => l.target)]
  }
}
