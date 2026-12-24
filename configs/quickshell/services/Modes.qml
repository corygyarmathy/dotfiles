pragma Singleton

import Quickshell

Singleton {
  // Holds back notification popups. They still reach the history.
  property bool doNotDisturb: false
  // Each bar holds an idle inhibitor that follows this.
  property bool stayAwake: false
}
