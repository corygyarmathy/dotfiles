// Tray menus are drawn by Qt Widgets, which needs a QApplication.
//@ pragma UseQApplication
// The default is named after the path of this file, which a rebuild changes.
//@ pragma StateDir $BASE/quickshell/desktop

import Quickshell
import qs.bar
import qs.launcher
import qs.notifications
import qs.services

ShellRoot {
  Variants {
    model: Quickshell.screens

    Bar {}
  }

  Popups {}

  LazyLoader {
    active: Launcher.open

    LauncherWindow {}
  }
}
