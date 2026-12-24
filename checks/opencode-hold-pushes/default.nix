# checks/opencode-hold-pushes
#
# Which phone notifications configs/opencode/plugins/hold-finished-pushes.js
# lets through. Every way for it to be wrong is a notification that does not
# arrive, which nobody notices.
{ pkgs, self }:
let
  units = self.nixosConfigurations.xps15.config.home-manager.users.coryg.systemd.user.services;
in
# The plugin reads the screen lock from these two units by name.
assert pkgs.lib.assertMsg (
  units ? quickshell-lock && units ? hyprlock
) "hold-finished-pushes.js asks for lock screen units that xps15 does not have";
pkgs.runCommand "check-opencode-hold-pushes" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
  mkdir bin
  cat >bin/systemctl <<'EOF'
  #!${pkgs.runtimeShell}
  [ "$*" = "--user --quiet is-active quickshell-lock.service hyprlock.service" ] || exit 0
  [ "$LOCKED" = yes ] || exit 3
  EOF
  chmod +x bin/systemctl
  export PATH="$PWD/bin:$PATH"

  # Node takes a .js file for CommonJS unless told otherwise; OpenCode does not.
  cp ${../../configs/opencode/plugins/hold-finished-pushes.js} plugin.mjs
  PLUGIN="$PWD/plugin.mjs" node --test ${./test.mjs}
  touch $out
''
