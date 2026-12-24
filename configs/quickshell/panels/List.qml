import QtQuick
import QtQuick.Window
import qs.services
import qs.theme

// A list of rows. When a keybind opened the panel, the first row of its primary
// list takes the focus.
Rectangle {
  id: root

  property bool primary: true
  default property alias content: column.data
  width: parent?.width ?? 0
  height: column.height + Theme.space
  radius: Theme.radiusChip
  color: Theme.bgSurface

  readonly property bool active: Window.active

  onActiveChanged: Qt.callLater(focusFirst)

  function focusFirst(): void {
    // A row in a window that is not up yet cannot hold the focus.
    if (!primary || !Panels.byKeyboard || !active)
      return;
    const rows = column.visibleChildren.filter(c => c.activeFocusOnTab).sort((a, b) => a.y - b.y);
    if (rows.length > 0) {
      // Once only, so rows that arrive later do not take the focus back.
      Panels.byKeyboard = false;
      rows[0].forceActiveFocus(Qt.TabFocusReason);
    }
  }

  Column {
    id: column

    x: Theme.spaceHalf
    y: Theme.spaceHalf
    width: parent.width - Theme.space
    // After all the rows have been placed, and not after the first of them.
    onPositioningComplete: Qt.callLater(root.focusFirst)
  }
}
