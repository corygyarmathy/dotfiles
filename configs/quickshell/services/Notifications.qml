pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// The notification daemon, and the history it keeps.
//
// A popup going away does not close its notification. The sender is told only
// when it is cleared from the history, so its actions work until then.
Singleton {
  id: root

  readonly property int historyLength: 50

  // Newest first.
  property var entries: []
  // Critical ones first, because they stay until they are dealt with. Not a
  // sort, because this engine's does not keep the order of equals.
  readonly property var popups: [...entries.filter(e => e.popup && e.critical), ...entries.filter(e => e.popup && !e.critical)]
  readonly property int unread: entries.filter(e => e.unread).length

  function remove(entry: var): void {
    if (!entries.includes(entry))
      return;
    entries = entries.filter(e => e !== entry);
    if (entry.live)
      entry.source.dismiss();
    entry.destroy();
  }

  function clear(): void {
    entries.forEach(remove);
  }

  function closePopups(): void {
    popups.forEach(e => e.close());
  }

  // The history is open, and shows what the popups did.
  function markRead(): void {
    closePopups();
    entries.forEach(e => e.unread = false);
  }

  // Bold, italics and underline are kept. Any other tag is not, because an
  // image would be fetched from wherever the sender says.
  function safeMarkup(body: string): string {
    return body.replace(/<br\s*\/?>/gi, "\n").replace(/<(?!\/?[biu]>)[^<>]*>/gi, "").replace(/<(?!\/?[biu]>)/gi, "&lt;").replace(/\n/g, "<br>");
  }

  function iconSource(notification: Notification): string {
    const themed = "image://icon/";
    const image = notification.image;
    if (image !== "" && !image.startsWith(themed))
      return image;
    // A name that the icon theme does not have gives no icon.
    const name = image.slice(themed.length) || notification.appIcon;
    if (name.startsWith("/"))
      return `file://${name}`;
    return name === "" || name.startsWith("file:") ? name : Quickshell.iconPath(name, true);
  }

  Connections {
    target: Modes

    function onDoNotDisturbChanged(): void {
      if (Modes.doNotDisturb)
        root.entries.forEach(e => e.popup = false);
    }
  }

  NotificationServer {
    actionsSupported: true
    bodyMarkupSupported: true
    imageSupported: true
    persistenceSupported: true

    onNotification: notification => {
      // Transient means that it is not for the history, so there is nowhere to
      // hold it back.
      if (notification.transient && Modes.doNotDisturb)
        return;
      notification.tracked = true;
      const entry = entryComponent.createObject(root, {
        source: notification
      });
      entry.show();
      root.entries.slice(root.historyLength).forEach(root.remove);
    }
  }

  Component {
    id: entryComponent

    Scope {
      id: entry

      required property Notification source

      property date time
      property bool popup: false
      property bool unread: false
      // Whether the sender still has it open. Its actions do nothing after that.
      property bool live: true
      // The pointer is on it, so it is being read.
      property bool held: false

      readonly property bool critical: source.urgency === NotificationUrgency.Critical
      readonly property string body: root.safeMarkup(source.body)
      readonly property string icon: root.iconSource(source)
      // -1 when the sender gives no progress.
      readonly property int progress: source.hints.value ?? -1
      readonly property var actions: live ? source.actions : []
      readonly property var defaultAction: actions.find(a => a.identifier === "default") ?? null

      // The sender's own time, where 0 is until closed and -1 is up to us.
      readonly property int timeout: source.expireTimeout >= 0 ? source.expireTimeout : critical ? 0 : source.urgency === NotificationUrgency.Low ? 10000 : 15000

      function show(): void {
        // One that is already up keeps its place.
        if (!popup)
          root.entries = [entry, ...root.entries.filter(e => e !== entry)];
        time = new Date();
        unread = Panels.name !== "calendar";
        popup = !Modes.doNotDisturb;
        timer.restart();
        if (!popup || timeout === 0)
          timer.stop();
      }

      // By hand, so it has been seen.
      function close(): void {
        unread = false;
        popup = false;
      }

      function invoke(action: var): void {
        action.invoke();
        close();
      }

      onHeldChanged: held || !popup || timeout === 0 ? timer.stop() : timer.restart()

      onPopupChanged: {
        if (!popup)
          held = false;
        if (!popup && source.transient)
          root.remove(entry);
      }

      Timer {
        id: timer

        interval: entry.timeout
        onTriggered: entry.popup = false
      }

      // Keeps the text readable after the sender closes the notification.
      RetainableLock {
        object: entry.source
        locked: true
      }

      Connections {
        target: entry.source

        function onClosed(): void {
          entry.live = false;
          entry.popup = false;
        }

        // The sender replaced the text, which is news again.
        function onSummaryChanged(): void {
          Qt.callLater(entry.show);
        }

        function onBodyChanged(): void {
          Qt.callLater(entry.show);
        }

        function onHintsChanged(): void {
          Qt.callLater(entry.show);
        }
      }
    }
  }
}
