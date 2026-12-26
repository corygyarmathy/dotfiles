# xps15's OneDrive client: who runs it, what it skips, and that it waits for a
# person after a filter change.
#
# All three go wrong quietly. The greeter's client fails and restarts where
# nobody looks (#482), an ignored skip_file line syncs OneNote files again
# (#481), and a client restarted on a config it has refused never stops.
#
# Not a VM: the client reads its config, and refuses one, before it contacts
# Microsoft. Both can be seen in the build sandbox, which has no network.
{ pkgs, self }:
let
  inherit (pkgs) lib;
  inherit (self.nixosConfigurations.xps15) config;
  unit = name: pkgs.writeText name config.systemd.user.units.${name}.text;
  launcher = unit "onedrive-launcher.service";
  client = unit "onedrive@.service";
  clientConfig =
    pkgs.writeText "onedrive-config"
      config.home-manager.users.coryg.xdg.configFile."onedrive/config".text;
in
pkgs.runCommand "check-onedrive" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }

  for unit in ${launcher} ${client}; do
    grep -qx 'ConditionUser=coryg' "$unit" || fail "$unit runs for users other than coryg"
  done

  export HOME=$PWD
  mkdir conf
  cp ${clientConfig} conf/config
  onedrive() { ${lib.getExe config.services.onedrive.package} --confdir="$PWD/conf" "$@"; }

  # The defaults first: setting skip_file replaces them.
  grep -Fx 'skip_file = "~*|.~*|*.tmp|*.swp|*.partial|*.one|*.onetoc2"' conf/config \
    || fail "the config does not have the expected skip_file line"
  onedrive --display-config | tee shown
  grep -Eq "'skip_file' += ~\*\|\.~\*\|\*\.tmp\|\*\.swp\|\*\.partial\|\*\.one\|\*\.onetoc2$" shown \
    || fail "the client does not read the skip_file line as written"
  ! grep -q 'missing important default entries' shown \
    || fail "skip_file drops an entry the client skips by default"

  # As after a rebuild that added skip_file: signed in, and last run without it.
  grep -v '^skip_file' conf/config > conf/.config.backup
  echo previous > conf/.config.hash
  echo token > conf/refresh_token
  echo state > conf/items.sqlite3
  rc=0
  onedrive --monitor > refused 2>&1 || rc=$?
  cat refused
  grep -q 'a --resync is required' refused || fail "the client accepts a new skip_file without a --resync"
  [ "$(cat conf/items.sqlite3)" = state ] || fail "the refusing client touched its sync state"
  grep -Eq "^RestartPreventExitStatus=(.* )?$rc( |$)" ${client} \
    || fail "systemd restarts the client after it asks for a --resync (exit status $rc)"

  touch $out
''
