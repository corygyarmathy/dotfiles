// Tray menus are drawn by Qt Widgets, which needs a QApplication.
//@ pragma UseQApplication

import Quickshell
import qs.bar

ShellRoot {
  Variants {
    model: Quickshell.screens

    Bar {}
  }
}
