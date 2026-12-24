import QtQuick
import Quickshell
import qs.services
import qs.widgets

// The outputs or the microphones to choose from.
List {
  id: root

  required property var nodes
  required property var current

  Repeater {
    model: ScriptModel {
      values: root.nodes
    }

    ListRow {
      required property var modelData

      icon: Audio.nodeIcon(modelData)
      label: Audio.label(modelData)
      selected: modelData === root.current
      detail: selected ? "In use" : ""
      onClicked: Audio.use(modelData)
    }
  }

  ListRow {
    icon: "\u{F062E}" // tune
    label: "Open the mixer"
    onClicked: {
      Quickshell.execDetached(["pavucontrol"]);
      Panels.close();
    }
  }
}
