import QtQuick
import Quickshell

// Something the launcher can search. Its items are objects with a `label`, and
// as far as they apply:
//
//   icon, image   a glyph, or a picture that goes before it
//   note, detail  text after the label, and at the end of the row
//   words         more text to search
//   key           what to count its uses by, for the order
//   run           what choosing it does
//   query         or the query that choosing it leads to
Scope {
  id: root

  property string prefix: ""
  required property string name
  required property string icon
  // The keybind.
  property string hint: ""
  property bool active: false
  property var items: []

  // Time to read the items again.
  signal opened

  onActiveChanged: {
    if (active)
      opened();
  }

  // How well one word matches: the start of the name, the start of a word in
  // it, anywhere in it, then anywhere else. Nothing if it does not.
  function match(item: var, word: string): int {
    const name = item.label.toLowerCase();
    if (name.startsWith(word))
      return 0;
    const at = name.indexOf(word);
    if (at > 0)
      return /[^a-z0-9]/.test(name[at - 1]) ? 1 : 2;
    return `${item.words ?? ""} ${item.note ?? ""} ${item.detail ?? ""}`.toLowerCase().includes(word) ? 3 : -1;
  }

  // What to show. A source can put something of its own before the matches.
  function find(text: string, uses: var): var {
    return search(text, uses);
  }

  function search(text: string, uses: var): var {
    const words = text.toLowerCase().split(/\s+/).filter(w => w !== "");
    const found = [];
    items.forEach((item, index) => {
      let score = 0;
      for (const word of words) {
        const one = match(item, word);
        if (one < 0)
          return;
        score += one;
      }
      found.push({
        item: item,
        score: score,
        uses: item.key === undefined ? 0 : uses[prefix + item.key] ?? 0,
        index: index
      });
    });
    // The index last, because sorting does not keep equal items in order.
    return found.sort((a, b) => a.score - b.score || b.uses - a.uses || a.index - b.index).map(f => f.item);
  }
}
