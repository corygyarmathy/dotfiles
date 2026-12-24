pragma Singleton

import Quickshell
import Quickshell.Services.Mpris

Singleton {
  id: root

  // Paused from the bar, so it stays there to be resumed.
  property var paused: null
  readonly property var player: {
    const players = Mpris.players.values;
    return players.find(p => p.isPlaying) ?? players.find(p => p === paused) ?? null;
  }
  readonly property bool playing: player?.isPlaying ?? false
  readonly property string title: [player?.trackTitle, player?.trackArtist].filter(t => t).join(", ") || (player?.identity ?? "")

  function toggle(): void {
    if (!player?.canTogglePlaying)
      return;
    paused = player;
    player.togglePlaying();
  }

  function next(): void {
    if (player?.canGoNext)
      player.next();
  }

  function previous(): void {
    if (player?.canGoPrevious)
      player.previous();
  }
}
