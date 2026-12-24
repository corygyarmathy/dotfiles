# checks/quickshell-loads.nix
#
# The Quickshell config that xps15 would deploy loads without errors. A shell
# that does not load is a session with no bar and nothing to say so.
#
# Not a VM: the config needs a Wayland compositor, not a machine, and a
# headless sway runs in the build sandbox. Sway is not Hyprland, so this says
# nothing about workspaces behaving, only that the QML loads.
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
  inherit (host.config.home-manager.users.coryg.programs) quickshell;
in
pkgs.runCommand "check-quickshell-loads"
  {
    nativeBuildInputs = [
      quickshell.package
      pkgs.sway-unwrapped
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

    touch sway.conf
    WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      sway --config sway.conf >sway.log 2>&1 &
    sway=$!
    for _ in $(seq 100); do
      [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break
      sleep 0.1
    done
    [ -S "$XDG_RUNTIME_DIR/wayland-1" ] || { cat sway.log >&2; fail "sway did not start"; }
    export WAYLAND_DISPLAY=wayland-1 QT_QPA_PLATFORM=wayland

    # Panels are only created when they open, so open each of them as well.
    loads() { # loads <config dir>
      qs --no-color --path "$1" >qs.log 2>&1 &
      qs=$!
      for _ in $(seq 100); do
        grep -q 'Configuration Loaded' qs.log && break
        kill -0 $qs 2>/dev/null || return 1
        sleep 0.1
      done
      for section in wifi bluetooth audio microphone power; do
        qs ipc --path "$1" call panels quickSettings $section >>qs.log 2>&1 || return 1
        sleep 1
      done
      kill $qs
      wait $qs || true
      ! grep -qE 'WARN scene|ReferenceError|TypeError' qs.log
    }

    loads ${quickshell.configs.desktop} || { cat qs.log >&2; fail "the config does not load cleanly"; }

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
    broken "a panel that throws" panels/QuickSettings.qml "property int broken: doesNotExist"

    kill $sway
    touch $out
  ''
