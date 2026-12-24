import Quickshell
import qs.services
import "arithmetic.js" as Arithmetic

Source {
  id: root

  name: "Applications"
  icon: "\u{F003B}" // apps
  hint: "Super+R"

  items: DesktopEntries.applications.values.filter(e => !e.noDisplay).map(e => ({
        key: e.id,
        icon: root.icon,
        image: Quickshell.iconPath(e.icon, true),
        label: e.name,
        note: e.genericName === e.name ? "" : e.genericName,
        words: [...e.keywords, e.comment].join(" "),
        run: () => Run.start(e.runInTerminal ? ["term-run", ...e.command] : e.command, e.workingDirectory)
      })).sort((a, b) => a.label.localeCompare(b.label))

  function find(text: string, uses: var): var {
    const found = search(text, uses);
    const answer = Arithmetic.evaluate(text);
    if (answer === null)
      return found;
    return [
      {
        icon: "\u{F00EC}", // calculator
        label: answer,
        detail: "Copy",
        run: () => Quickshell.execDetached(["wl-copy", "--", answer])
      },
      ...found
    ];
  }
}
