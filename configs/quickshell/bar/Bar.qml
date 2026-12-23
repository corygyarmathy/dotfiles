import QtQuick
import Quickshell
import qs.theme

PanelWindow {
  id: bar

  required property var modelData

  screen: modelData
  implicitWidth: Theme.bar
  color: Theme.bgBase

  anchors {
    left: true
    top: true
    bottom: true
  }

  Workspaces {
    id: navigation

    output: bar.screen?.name ?? ""

    anchors {
      top: parent.top
      topMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }

  Tray {
    // What is left once the groups that are never dropped have their space.
    availableHeight: clock.y - (navigation.y + navigation.height) - 2 * Theme.spaceLoose

    anchors {
      bottom: clock.top
      bottomMargin: Theme.spaceLoose
      horizontalCenter: parent.horizontalCenter
    }
  }

  Clock {
    id: clock

    anchors {
      bottom: parent.bottom
      bottomMargin: Theme.space
      horizontalCenter: parent.horizontalCenter
    }
  }
}
