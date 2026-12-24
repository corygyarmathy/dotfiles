// The lock screen. It is a program of its own, so that nothing the shell does
// can take it down. It locks as soon as it starts, and leaves only once the
// password was right. Its unit deals with every other way it can end.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.lock

ShellRoot {
  WlSessionLock {
    id: session

    locked: true
    // Tells systemd that the lock holds, which `systemctl start` waits for.
    onSecureChanged: if (secure)
      ready.running = true

    LockSurface {}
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
