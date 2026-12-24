pragma Singleton

import QtQuick
import Quickshell

// Which side of a screen the bar is on: the one with no other screen beyond
// it, so that windows stay near the middle of the desk. A screen with a
// neighbour on both sides, or on neither, has its bar on the left.
Singleton {
  function isRight(screen: var): bool {
    if (!screen)
      return false;
    const screens = Quickshell.screens;
    return screens.some(s => s.x + s.width <= screen.x) && !screens.some(s => s.x >= screen.x + screen.width);
  }

  // The direction in which something opens from the bar.
  function inward(screen: var): int {
    return isRight(screen) ? Edges.Left : Edges.Right;
  }
}
