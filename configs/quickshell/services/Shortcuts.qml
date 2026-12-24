pragma Singleton

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Everything a key can do. Hyprland tells the shell directly, by the name here
// after "desktop:", because starting a program to pass it on takes longer than
// showing the result.
Singleton {
  id: root

  readonly property var actions: ({
      "launcher-apps": () => Launcher.toggle(Launcher.apps),
      "launcher-windows": () => Launcher.toggle(Launcher.windows),
      "launcher-clipboard": () => Launcher.toggle(Launcher.clipboard),
      "launcher-projects": () => Launcher.toggle(Launcher.projects),
      "launcher-keybinds": () => Launcher.toggle(Launcher.binds),
      "panel-network": () => panel("network"),
      "panel-bluetooth": () => panel("bluetooth"),
      "panel-audio": () => panel("audio"),
      "panel-battery": () => panel("battery"),
      "panel-display": () => panel("display"),
      "panel-calendar": () => panel("calendar"),
      "panel-system": () => panel("system"),
      "panel-session": () => panel("session"),
      "do-not-disturb": () => Modes.doNotDisturb = !Modes.doNotDisturb,
      "night-light": () => NightLight.toggle(),
      "volume-up": () => Osd.changeVolume(5),
      "volume-down": () => Osd.changeVolume(-5),
      "mute": () => Osd.toggleMute(),
      "mute-microphone": () => Osd.toggleMicrophone(),
      "brightness-up": () => Osd.changeBrightness(5),
      "brightness-down": () => Osd.changeBrightness(-5)
    })

  function panel(name: string): void {
    Panels.toggle(name, Panels.focusedOutput(), true);
  }

  Variants {
    model: Object.keys(root.actions)

    GlobalShortcut {
      required property string modelData

      appid: "desktop"
      name: modelData
      onPressed: root.actions[modelData]()
    }
  }

  // The same by hand, for a check or a script.
  IpcHandler {
    target: "shortcuts"

    function press(name: string): string {
      if (!(name in root.actions))
        return `unknown shortcut: ${name}`;
      root.actions[name]();
      return "ok";
    }
  }
}
