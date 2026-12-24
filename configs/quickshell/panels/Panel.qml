import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.services
import qs.theme

// The frame every panel shares: fused to the bar beside the icon that opened
// it, and growing away from the nearer end of the screen.
PanelWindow {
  id: root

  required property var host
  required property Item icon
  // The name that opens this panel.
  required property string panel
  property real contentWidth: Theme.space * 44
  default property alias content: column.data

  readonly property real edge: 2 * Theme.spaceLoose
  readonly property real iconTop: icon.mapToItem(null, 0, 0).y
  readonly property bool growsDown: iconTop + icon.height / 2 < host.height / 2
  readonly property real offset: growsDown ? iconTop : host.height - iconTop - icon.height

  screen: host.screen
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "quickshell:panel"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

  implicitWidth: contentWidth + edge + Theme.borderWidth
  implicitHeight: Math.min(column.height + edge, host.height - 2 * Theme.space)

  anchors {
    left: true
    top: growsDown
    bottom: !growsDown
  }

  margins {
    readonly property real inset: Math.max(Theme.space, Math.min(root.offset, root.host.height - root.implicitHeight - Theme.space))

    left: Theme.bar
    top: inset
    bottom: inset
  }

  // Ends when something outside these windows is clicked, on any output.
  HyprlandFocusGrab {
    active: true
    windows: [root, root.host]
    // Opening another panel also ends this one's, and must not close that one.
    onCleared: {
      if (Panels.name === root.panel)
        Panels.close();
    }
  }

  Rectangle {
    id: frame

    readonly property Item focused: Window.activeFocusItem

    // The left border is drawn under the bar's edge, so there is no seam.
    anchors.fill: parent
    anchors.leftMargin: -Theme.borderWidth
    topRightRadius: Theme.radiusSurface
    bottomRightRadius: Theme.radiusSurface
    color: Theme.bgBase
    border.width: Theme.borderWidth
    border.color: Theme.border

    function step(forward: bool): void {
      (focused ?? column).nextItemInFocusChain(forward).forceActiveFocus(Qt.TabFocusReason);
    }

    // Keep what the keyboard has reached in view.
    onFocusedChanged: {
      if (!focused || focused === scope)
        return;
      const top = focused.mapToItem(column, 0, 0).y;
      if (top < flick.contentY)
        flick.contentY = top;
      else if (top + focused.height > flick.contentY + flick.height)
        flick.contentY = top + focused.height - flick.height;
    }

    FocusScope {
      id: scope

      anchors.fill: parent
      focus: true

      Keys.onEscapePressed: Panels.close()
      Keys.onDownPressed: frame.step(true)
      Keys.onUpPressed: frame.step(false)

      Flickable {
        id: flick

        anchors.fill: parent
        anchors.margins: Theme.spaceLoose
        contentHeight: column.height
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        clip: interactive

        Column {
          id: column

          width: flick.width
          spacing: Theme.space
        }
      }
    }
  }
}
