// The lock screen. It is a program of its own, so that nothing the shell does
// can take it down. It locks as soon as it starts, and leaves only once the
// password was right. Its unit deals with every other way it can end.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.lock

ShellRoot {
  id: root

  WlSessionLock {
    id: session

    locked: true
    // Tells systemd that the lock holds, which `systemctl start` waits for.
    onSecureChanged: if (secure)
      ready.running = true

    LockSurface {}
  }

  // Once every keyboard has been gone, which a resume and a visit to another
  // terminal both cause, Qt does not give this window the keyboard back
  // (6.12: it still counts it as focused). A new process gets it, and the exit
  // code is the one the unit starts another for.
  property bool hadKeyboard: false

  Connections {
    target: Qt.application

    function onActiveChanged(): void {
      if (Qt.application.active)
        root.hadKeyboard = true;
    }
  }

  Timer {
    // Longer than the keyboard takes from one output's lock screen to the next.
    interval: 250
    running: root.hadKeyboard && !Qt.application.active && !Password.checking
    onTriggered: Qt.exit(255)
  }

  Process {
    id: ready

    command: ["systemd-notify", "--ready"]
  }

  Connections {
    target: Password

    // Ending without unlocking first would leave the session locked.
    function onAccepted(): void {
      session.locked = false;
      Qt.quit();
    }
  }
}
