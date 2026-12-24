pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.launcher

// What the launcher searches. The first character of the query picks the
// source, and without a known prefix it is the applications.
//
// The sources live here and not in the window, because choosing something
// closes the window before it is done.
Singleton {
  id: root

  property string query: ""

  readonly property bool open: Panels.name === "launcher"
  readonly property var modes: [windows, clipboard, projects, binds, actions, prefixes]
  readonly property var source: modes.find(m => query.startsWith(m.prefix)) ?? apps
  readonly property string words: query.slice(source.prefix.length)
  readonly property var results: open ? source.find(words, memory.uses) : []

  function toggle(mode: var): void {
    if (open && source === mode) {
      Panels.close();
      return;
    }
    query = mode.prefix;
    if (!open)
      Panels.show("launcher", Panels.focusedOutput(), true, "");
  }

  function choose(item: var): void {
    if (item.query !== undefined) {
      query = item.query;
      return;
    }
    if (item.key !== undefined) {
      const key = source.prefix + item.key;
      memory.uses = Object.assign({}, memory.uses, {
        [key]: (memory.uses[key] ?? 0) + 1
      });
    }
    // First, so that focusing a window is not undone by this one closing.
    Panels.close();
    item.run?.();
  }

  Apps {
    id: apps

    active: root.open && root.source === this
  }

  Windows {
    id: windows

    active: root.open && root.source === this
  }

  Clipboard {
    id: clipboard

    active: root.open && root.source === this
  }

  Projects {
    id: projects

    active: root.open && root.source === this
  }

  Binds {
    id: binds

    active: root.open && root.source === this
  }

  Actions {
    id: actions

    active: root.open && root.source === this
  }

  Source {
    id: prefixes

    prefix: "/"
    name: "Modes"
    icon: "\u{F0349}" // magnify
    items: root.modes.filter(m => m !== prefixes).map(m => ({
          icon: m.icon,
          label: m.name,
          detail: m.hint,
          note: m.prefix,
          query: m.prefix
        }))
  }

  // How often each thing was chosen, so that what is used most comes first.
  FileView {
    path: Quickshell.statePath("launcher.json")
    // There is none before the first choice.
    printErrors: false
    onAdapterUpdated: writeAdapter()

    JsonAdapter {
      id: memory

      property var uses: ({})
    }
  }

  IpcHandler {
    target: "launcher"

    function toggle(mode: string): void {
      const found = {
        apps: apps,
        windows: windows,
        clipboard: clipboard,
        projects: projects,
        keybinds: binds,
        actions: actions,
        modes: prefixes
      }[mode];
      if (found)
        root.toggle(found);
    }
  }
}
