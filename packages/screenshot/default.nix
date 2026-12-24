# screenshot: the full screenshot suite under Print.
#
# One binding used to exist - Print
# ran `grimblast copy area` - and there was no way to save to a file, capture
# a window or a monitor, annotate, or pick a colour. This is the full set,
# with the region-to-clipboard case kept exactly as it was.
#
# Annotation is a second decision, so it is offered rather than forced: the
# save modes send a notification that says where the file is and has a button
# for it. A notification that is ignored leaves the file as it is. hyprpicker
# lives on its own binding rather than in this script.
#
# Files land in ~/Pictures/screenshots, which is where the machine's
# documentation images are already written from.
{
  lib,
  writeShellApplication,
  grimblast,
  satty,
  coreutils,
  libnotify,
}:
writeShellApplication {
  name = "screenshot";
  runtimeInputs = [
    grimblast
    coreutils
    libnotify
    satty
  ];

  text = ''
    # Usage: screenshot (area-copy|area-save|window|monitor)
    mode="''${1:?usage: screenshot (area-copy|area-save|window|monitor)}"
    dir="''${XDG_PICTURES_DIR:-$HOME/Pictures}/screenshots"
    mkdir -p "$dir"
    file="$dir/screenshot-$(date +%Y%m%d-%H%M%S).png"

    case "$mode" in
      area-copy)
        # The common case, unchanged from the original single binding.
        exec grimblast copy area
        ;;
      area-save)
        grimblast save area "$file"
        ;;
      window)
        grimblast copysave active "$file"
        ;;
      monitor)
        grimblast copysave output "$file"
        ;;
      *)
        echo "usage: screenshot (area-copy|area-save|window|monitor)" >&2
        exit 64
        ;;
    esac

    # Waits for as long as the notification can be answered, which in
    # Quickshell's history is until it is cleared. The limit is for a
    # notification daemon that went away without an answer.
    choice="$(timeout 1h notify-send --app-name=Screenshot --icon="$file" \
      --action=annotate=Annotate "Screenshot saved" "$file")" || exit 0
    if [ "$choice" = annotate ]; then
      exec satty --filename "$file" --output-filename "$file"
    fi
  '';

  meta = {
    description = "grimblast screenshot suite with optional satty annotation";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "screenshot";
  };
}
