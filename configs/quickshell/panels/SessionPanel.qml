import QtQuick
import qs.services
import qs.theme
import qs.widgets

// Nothing here asks again, because opening the panel was the first step.
Panel {
  panel: "session"
  contentWidth: Theme.space * 24

  List {
    Repeater {
      model: Session.actions

      ListRow {
        required property var modelData

        icon: modelData.icon
        label: modelData.label
        onClicked: {
          Panels.close();
          modelData.run();
        }
      }
    }
  }
}
