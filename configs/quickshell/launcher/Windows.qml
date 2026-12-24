import Quickshell
import Quickshell.Hyprland

// Most recently used first, and the current one last, so that Enter goes back
// to the window before.
Source {
  id: root

  prefix: "#"
  name: "Open windows"
  icon: "\u{F05AF}" // window-restore
  hint: "Super+W"
  onOpened: Hyprland.refreshToplevels()

  // Not an int, which cannot be infinite.
  function age(window: var): real {
    return window.lastIpcObject.focusHistoryID || Infinity;
  }

  items: [...Hyprland.toplevels.values].sort((a, b) => age(a) - age(b)).map(w => {
    const name = w.lastIpcObject.class ?? "";
    const entry = DesktopEntries.heuristicLookup(name);
    return {
      icon: root.icon,
      image: entry ? Quickshell.iconPath(entry.icon, true) : "",
      label: w.title,
      note: entry?.name ?? name,
      detail: w.workspace?.name ?? "",
      words: name,
      run: () => Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${w.address}" })`)
    };
  })
}
