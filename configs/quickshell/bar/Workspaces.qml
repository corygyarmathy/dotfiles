import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.theme

Column {
  id: root

  required property string output

  spacing: Theme.spaceHalf

  // Named workspaces have an id of -1 and follow the numbered ones.
  function compare(a: var, b: var): int {
    if (a.id > 0 && b.id > 0)
      return a.id - b.id;
    if (a.id > 0 || b.id > 0)
      return a.id > 0 ? -1 : 1;
    return a.name.localeCompare(b.name);
  }

  // Not HyprlandWorkspace.activate(): it omits the "name:" that Hyprland
  // needs to find a named workspace.
  function switchTo(workspace: var): void {
    const target = workspace.id > 0 ? workspace.name : `name:${workspace.name}`;
    Hyprland.dispatch(`hl.dsp.focus({ workspace = ${JSON.stringify(target)} })`);
  }

  Repeater {
    model: ScriptModel {
      values: Hyprland.workspaces.values.filter(w => w.monitor?.name === root.output && !w.name.startsWith("special")).sort(root.compare)
    }

    Rectangle {
      id: chip

      required property var modelData
      readonly property bool occupied: modelData.toplevels.values.length > 0

      width: Theme.bar - Theme.space
      height: Theme.space * 3
      radius: Theme.radiusChip

      // Filled when showing windows, an outline when showing nothing.
      color: (modelData.active && occupied) || mouse.containsMouse ? Theme.bgHover : "transparent"
      border.width: modelData.active && !occupied ? Theme.borderWidth : 0
      border.color: Theme.border

      Text {
        anchors.centerIn: parent
        text: chip.modelData.id > 0 ? chip.modelData.id : chip.modelData.name.slice(0, 2)
        color: chip.modelData.urgent ? Theme.dangerBright : chip.modelData.focused ? Theme.accent : Theme.fgSecondary
        font.family: Theme.mono
        font.pixelSize: Theme.textBody
        font.bold: chip.occupied
      }

      MouseArea {
        id: mouse

        anchors.fill: parent
        hoverEnabled: true
        onClicked: root.switchTo(chip.modelData)
      }
    }
  }
}
