# nixos-upgrade-status as waybar's {"text","tooltip","class"}.
{
  "applying": ["⟳", "", "applying"],
  "building": ["󰔟", "", "building"],
  "failed": ["⚠", ". Middle-click for logs.", "error"],
  "reboot": ["🔄", "", "reboot-needed"],
  "ready-reboot": ["🔄", ". Click to apply.", "reboot-needed"],
  "ready": ["📦", ". Click to apply.", "ready"],
  "up-to-date": ["✓", "", "up-to-date"]
}[.state] as [$text, $hint, $class]
| {text: $text, tooltip: (.detail + $hint), class: $class}
