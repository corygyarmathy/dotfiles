pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pam

// What is typed, shared by the lock screens of all outputs, and the check of it.
Singleton {
  id: root

  property string text: ""
  property bool wrong: false
  readonly property bool checking: pam.active

  signal accepted

  function edit(to: string): void {
    text = to;
    wrong = false;
  }

  function submit(): void {
    if (checking || text === "")
      return;
    wrong = false;
    if (!pam.start())
      fail();
  }

  // The password cannot be checked at all, and another try would not help.
  // Leaving with an error makes the unit start the fallback.
  function fail(): void {
    Qt.exit(1);
  }

  PamContext {
    id: pam

    config: "quickshell-lock"

    onResponseRequiredChanged: if (responseRequired)
      respond(root.text)

    onError: root.fail()

    onCompleted: result => {
      if (result === PamResult.Success) {
        root.accepted();
      } else if (result === PamResult.Error) {
        root.fail();
      } else {
        root.text = "";
        root.wrong = true;
      }
    }
  }
}
