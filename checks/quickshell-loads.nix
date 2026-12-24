# checks/quickshell-loads.nix
#
# The Quickshell config that xps15 would deploy loads without errors. A shell
# that does not load is a session with no bar and nothing to say so.
#
# Not a VM: the config needs a Wayland compositor, not a machine, and a
# headless sway runs in the build sandbox. Sway is not Hyprland, so this says
# nothing about workspaces behaving, only that the QML loads and that each
# output has its bar on the correct side.
#
# Loading is not enough on its own. A syntax error makes `qs` exit, but a
# binding that throws only logs a warning and still reports a successful load.
# Both kinds of breakage are run through the same function below, so that a
# Quickshell release that words its log differently fails here instead of
# turning the check into one that always passes.
{
  pkgs,
  self,
}:
let
  host = self.nixosConfigurations.xps15.extendModules {
    modules = [ { home-manager.users.coryg.cg.home.desktop.shell = pkgs.lib.mkForce "quickshell"; } ];
  };
  user = host.config.home-manager.users.coryg;
  inherit (user.programs) quickshell;

  # Building the host checks these for the shell it has. This holds for
  # Quickshell even while the host is back on the classic one.
  failed = map (a: a.message) (pkgs.lib.filter (a: !a.assertion) user.assertions);
in
assert pkgs.lib.assertMsg (failed == [ ]) (pkgs.lib.concatStringsSep "\n" failed);
pkgs.runCommand "check-quickshell-loads"
  {
    nativeBuildInputs = [
      quickshell.package
      pkgs.sway-unwrapped
      pkgs.dbus
      pkgs.jq
      self.packages.x86_64-linux.top-processes
      self.packages.x86_64-linux.keybind-sheet.parse
      pkgs.libnotify
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.nerd-fonts.hack ]; };
    LANG = "C.UTF-8";
  }
  ''
    fail() { echo "FAIL: quickshell-loads: $*" >&2; exit 1; }

    export HOME="$PWD/home"
    # Short, because a Wayland socket path is limited to about 108 bytes.
    export XDG_RUNTIME_DIR="$(mktemp -d /tmp/qs.XXXX)"
    mkdir -p "$HOME"

    # For the launcher to list.
    export XDG_DATA_HOME="$HOME/.local/share"
    mkdir -p "$XDG_DATA_HOME/applications"
    printf '[Desktop Entry]\nType=Application\nName=Example\nExec=true\n' \
      >"$XDG_DATA_HOME/applications/example.desktop"

    cat >sway.conf <<'EOF'
    output HEADLESS-1 resolution 1920x1080 position 1920 0
    output HEADLESS-2 resolution 1920x1080 position 0 0
    EOF
    WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      sway --config sway.conf >sway.log 2>&1 &
    sway=$!
    for _ in $(seq 100); do
      [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break
      sleep 0.1
    done
    [ -S "$XDG_RUNTIME_DIR/wayland-1" ] || { cat sway.log >&2; fail "sway did not start"; }
    export WAYLAND_DISPLAY=wayland-1 QT_QPA_PLATFORM=wayland
    # Without a GPU, no window would appear.
    export QT_QUICK_BACKEND=software
    export SWAYSOCK="$(echo "$XDG_RUNTIME_DIR"/sway-ipc.*.sock)"

    dbus-daemon --config-file=${pkgs.dbus}/share/dbus-1/session.conf \
      --address="unix:path=$XDG_RUNTIME_DIR/bus" --nofork >dbus.log 2>&1 &
    dbus=$!
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"

    # Hyprland ignores a bind to a name that the shell does not have.
    shortcuts=$(grep -o 'global("desktop:[^"]*' ${../configs/hypr/shell-binds-quickshell.lua} | cut -d: -f2)
    [ -n "$shortcuts" ] || fail "no shortcuts found"

    # Panels are only created when they open, so open each of them as well. The
    # same goes for the volume display and popups, and the calendar then lists
    # the notification.
    loads() { # loads <config dir>
      qs --no-color --path "$1" >qs.log 2>&1 &
      qs=$!
      for _ in $(seq 100); do
        grep -q 'Configuration Loaded' qs.log && break
        kill -0 $qs 2>/dev/null || return 1
        sleep 0.1
      done
      timeout 10 notify-send --action=open=Open --hint=int:value:40 \
        --urgency=critical summary "<b>body</b>" >notify.log 2>&1 &
      sleep 1
      # Everything a key is bound to, which opens every panel and launcher mode.
      for name in $shortcuts; do
        [ "$(qs ipc --path "$1" call shortcuts press "$name" 2>>qs.log)" = ok ] || {
          echo "shortcut $name does not work" >>qs.log
          return 1
        }
        sleep 0.7
      done
      kill $qs
      wait $qs || true
      ! grep -qE 'WARN scene|ReferenceError|TypeError' qs.log
    }

    # Panels all open on one output, so run it with the outputs both ways round
    # for them to open from a bar on either side.
    loads ${quickshell.configs.desktop} || { cat qs.log >&2; fail "the config does not load cleanly"; }
    swaymsg output HEADLESS-1 position 0 0, output HEADLESS-2 position 1920 0
    loads ${quickshell.configs.desktop} || { cat qs.log >&2; fail "the config does not load cleanly with the outputs swapped"; }
    swaymsg output HEADLESS-1 position 1920 0, output HEADLESS-2 position 0 0

    # The side of each output's bar, by output name, from the space it reserves.
    sides() {
      { swaymsg -rt get_outputs; swaymsg -rt get_workspaces; } | jq -rs '
        .[1] as $workspaces
        | [ .[0] | sort_by(.name)[] | select(.active) | . as $output
            | $workspaces[] | select(.output == $output.name and .visible)
            | if .rect.width == $output.rect.width then "none"
              elif .rect.x > $output.rect.x then "left"
              else "right" end ]
        | join(" ")'
    }
    expect() { # expect <label> <sides>
      for _ in $(seq 50); do
        [ "$(sides)" = "$2" ] && return
        sleep 0.1
      done
      cat qs.log >&2
      fail "$1: expected bars on '$2', got '$(sides)'"
    }

    # One shell throughout, because monitors come and go while it runs.
    qs --no-color --path ${quickshell.configs.desktop} >qs.log 2>&1 &
    qs=$!
    expect "side by side" "right left"
    swaymsg output HEADLESS-1 position 0 0, output HEADLESS-2 position 1920 0
    expect "swapped" "left right"
    swaymsg output HEADLESS-2 position 0 1080
    expect "stacked" "left left"
    swaymsg create_output
    swaymsg output HEADLESS-2 position 1920 0, output HEADLESS-3 resolution 1920x1080 position 3840 0
    expect "three in a row" "left left right"
    swaymsg output HEADLESS-3 disable
    expect "one unplugged" "left right"
    swaymsg output HEADLESS-2 disable
    expect "one left" "left"
    kill $qs
    wait $qs || true
    ! grep -qE 'WARN scene|ReferenceError|TypeError' qs.log || { cat qs.log >&2; fail "moving outputs logs errors"; }
    swaymsg output HEADLESS-1 position 1920 0, output HEADLESS-2 enable position 0 0

    broken() { # broken <label> <file> <line to add inside its root>
      rm -rf broken
      cp -r ${quickshell.configs.desktop} broken
      chmod -R u+w broken
      sed -i "0,/^[A-Z][A-Za-z]* {/s//&\n  $3/" "broken/$2"
      ! cmp -s "broken/$2" "${quickshell.configs.desktop}/$2" || fail "$1: nothing was broken"
      ! loads broken || { cat qs.log >&2; fail "$1 was not caught"; }
    }
    broken "a syntax error" shell.qml "property int broken: {"
    broken "a binding that throws" shell.qml "property int broken: doesNotExist"
    broken "a panel that throws" panels/DisplayPanel.qml "property int broken: doesNotExist"
    broken "a launcher that throws" launcher/LauncherWindow.qml "property int broken: doesNotExist"
    broken "a popup that throws" notifications/Card.qml "property int broken: doesNotExist"

    kill $sway $dbus
    touch $out
  ''
