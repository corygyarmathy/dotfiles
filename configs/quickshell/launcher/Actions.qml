import Quickshell
import qs.services

// What the bar can do, by name.
Source {
  id: root

  prefix: ">"
  name: "Actions"
  icon: "\u{F0241}" // flash

  function panel(name: string, icon: string, label: string, detail: string): var {
    return {
      icon: icon,
      label: label,
      detail: detail,
      run: () => Panels.show(name, Panels.focusedOutput(), true, "")
    };
  }

  function mode(on: bool, icon: string, label: string, detail: string, toggle: var): var {
    return {
      icon: icon,
      label: label,
      note: on ? "On" : "Off",
      detail: detail,
      run: toggle
    };
  }

  items: [
    ...Session.actions,
    mode(Modes.doNotDisturb, "\u{F009B}", "Do not disturb", "Super+N", () => Modes.doNotDisturb = !Modes.doNotDisturb),
    mode(Modes.stayAwake, "\u{F0176}", "Stay awake", "", () => Modes.stayAwake = !Modes.stayAwake),
    mode(Modes.night.on, "\u{F0594}", "Night light", "", () => Modes.night.toggle()),
    mode(Audio.micMuted, "\u{F036D}", "Mute microphone", "", () => Audio.toggleMic()),
    panel("network", "\u{F05A9}", "Network", "Super+Shift+W"),
    panel("bluetooth", "\u{F00AF}", "Bluetooth", "Super+Shift+B"),
    panel("audio", "\u{F057E}", "Audio", "Super+Shift+A"),
    panel("battery", "\u{F0079}", "Battery", "Super+Shift+E"),
    panel("display", "\u{F00DF}", "Display", "Super+Shift+S"),
    panel("system", "\u{F061A}", "System", "Super+I"),
    panel("calendar", "\u{F00ED}", "Calendar and notifications", "Super+M")
  ]
}
