import QtQuick
import Quickshell
import Quickshell.Io

// Something another program keeps on or off, and does not announce changes to.
Scope {
  id: root

  required property var readCommand
  // What readCommand prints when this is on, and when it is off. Anything else
  // means the program did not answer.
  required property string onText
  required property string offText
  required property var turnOn
  required property var turnOff

  property bool on: false
  property bool available: false

  function refresh(): void {
    reader.running = true;
  }

  function toggle(): void {
    writer.exec(on ? turnOff : turnOn);
  }

  Process {
    id: reader

    command: root.readCommand
    stdout: StdioCollector {
      onStreamFinished: {
        const answer = text.trim();
        root.available = answer === root.onText || answer === root.offText;
        root.on = answer === root.onText;
      }
    }
  }

  Process {
    id: writer

    onExited: root.refresh()
  }
}
