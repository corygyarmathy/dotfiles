# checks/cloudflared-route-dns.nix
#
# A public hostname that cannot be registered fails the unit, after every other
# one has been tried. Nothing else reports it: the fleet's resolver answers with
# the LAN address, so the service's own probe passes. Runs the evaluated script
# with a stand-in for `cloudflared`.
{ pkgs, testLib }:
let
  service =
    (testLib.evalService [
      ../modules/services/cloudflare-tunnel.nix
      {
        cg.service.cloudflare-tunnel = {
          enable = true;
          domain = "example.com";
        };
        cg.publish =
          pkgs.lib.genAttrs
            [
              "one"
              "two"
              "three"
            ]
            (_: {
              port = 80;
              localOnly = false;
            });
      }
    ]).config.systemd.services.cloudflared-route-dns;
in
pkgs.runCommand "check-cloudflared-route-dns" { script = toString service.serviceConfig.ExecStart; }
  ''
    # FAILS is how many times each registration of `two` is refused.
    cat >cloudflared <<'EOF'
    #!${pkgs.runtimeShell}
    host="''${@: -1}"
    echo "$host" >>calls
    [ "$host" != two.example.com ] || [ "$(grep -c "^$host$" calls)" -gt "$FAILS" ]
    EOF
    chmod +x cloudflared
    echo tunnel >tunnel-id
    sed -e "s|/nix/store/[^ ]*/bin/cloudflared|$PWD/cloudflared|" \
      -e "s|/run/secrets/cloudflare/tunnel-id|$PWD/tunnel-id|" "$script" >script
    grep -q "$PWD/cloudflared" script || { echo "FAIL: nothing to stand in for" >&2; exit 1; }

    # expect <what> <refusals> <status> <calls for two>
    expect() {
      : >calls
      rc=0
      FAILS="$2" ROUTE_RETRY_DELAY=0 ${pkgs.runtimeShell} script >out 2>&1 || rc=$?
      [ "$rc" = "$3" ] || { echo "FAIL: $1: exited $rc, expected $3" >&2; cat out >&2; exit 1; }
      for want in "one 1" "two $4" "three 1"; do
        set -- "$1" "$2" "$3" "$4" $want
        [ "$(grep -c "^$5.example.com$" calls)" = "$6" ] \
          || { echo "FAIL: $1: $5 not tried $6 times" >&2; cat calls >&2; exit 1; }
      done
      echo "ok: $1"
    }
    expect "all registered" 0 0 1
    expect "a passing error is retried" 2 0 3
    expect "a lasting error fails the unit" 99 1 5
    grep -q "two.example.com" out || { echo "FAIL: does not name the hostname" >&2; exit 1; }
    touch $out
  ''
