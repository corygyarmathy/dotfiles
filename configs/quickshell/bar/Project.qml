import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.theme
import qs.widgets

// The project open on this output. Only projects have named workspaces, and the
// workspace chip has room for two letters of it.
BarButton {
  id: root

  required property string output
  readonly property string name: {
    const workspace = Hyprland.workspaces.values.find(w => w.active && w.monitor?.name === output);
    return workspace && workspace.id < 0 && !workspace.name.startsWith("special") ? workspace.name : "";
  }

  visible: name !== ""
  height: visible ? label.width + Theme.spaceLoose : 0
  tip: `Project: ${name}`
  hint: "Click to switch, Super+P"
  onClicked: Quickshell.execDetached(["project-launcher", "pick"])

  Label {
    id: label

    anchors.centerIn: parent
    // Read from the bottom up, like the spine of a book beside the edge.
    rotation: -90
    width: Math.min(implicitWidth, Theme.space * 20)
    text: root.name
    color: Theme.fgSecondary
  }
}
