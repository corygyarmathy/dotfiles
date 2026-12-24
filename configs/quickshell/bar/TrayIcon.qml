import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.services
import qs.theme
import qs.widgets

// Left click opens something, as it does everywhere else on the bar. Right
// click is the application's own main action, for one that has a menu as well.
BarButton {
  id: root

  required property SystemTrayItem modelData

  height: width
  open: menu.visible
  tip: modelData.tooltipTitle || modelData.title || modelData.id
  hint: modelData.hasMenu && !modelData.onlyMenu ? "Right-click to open the application" : ""

  onClicked: modelData.hasMenu ? menu.open() : modelData.activate()
  onOtherClicked: button => {
    if (button === Qt.MiddleButton)
      modelData.secondaryActivate();
    else if (modelData.onlyMenu)
      menu.open();
    else
      modelData.activate();
  }
  onScrolled: up => modelData.scroll(up ? 120 : -120, false)

  IconImage {
    anchors.centerIn: parent
    implicitSize: Theme.icon
    source: root.modelData.icon
  }

  QsMenuAnchor {
    id: menu

    menu: root.modelData.menu
    anchor.item: root
    anchor.edges: OuterEdge.inward(root.QsWindow.window?.screen)
    anchor.gravity: anchor.edges
  }
}
