# Runs the ZFS exporter's evaluated script, on the unit's own PATH, against a
# stand-in `zpool`. A VM test would need a pool that can be made to fail.
{ pkgs, testLib }:
let
  service =
    (testLib.evalService [
      ../modules/services/monitoring/monitoring.nix
      {
        networking.hostId = "00000000";
        boot.supportedFilesystems = [ "zfs" ];
        cg.service.monitoring = {
          enable = true;
          zfs.enable = true;
        };
      }
    ]).config.systemd.services.zfs-health-exporter;

  # Two disks directly under the pool, as on homelab02.
  zpool = pkgs.writeShellScript "zpool" ''
    set -u
    state=ONLINE pool="0 0 0" diskA="ONLINE 0 0 0"
    scan="scrub repaired 0B in 05:12:44 with 0 errors on Sun Dec 20 05:12:45 2026"
    case "$CASE" in
      healthy) ;;
      # Repaired or retried errors stay on the disk's own line.
      disk-errors) diskA="ONLINE 2 3 7" ;;
      degraded)
        state=DEGRADED pool="0 0 4" diskA="DEGRADED 0 0 12  too many errors"
        scan="scrub repaired 0B in 05:12:44 with 4 errors on Sun Dec 20 05:12:45 2026" ;;
      scrubbing) scan="scrub in progress since Sun Dec 20 00:00:01 2026" ;;
      no-pool) [ "$1" = list ] && exit 0 ;;
      broken) echo "cannot open '/dev/zfs'" >&2; exit 1 ;;
      status-broken) [ "$1" = status ] && exit 1 ;;
      status-unreadable) [ "$1" = status ] && { echo "a new layout"; exit 0; } ;;
    esac
    case "$*" in
      "list -H -o name") echo tank ;;
      "list -H -o health tank") echo "$state" ;;
      "status -p tank")
        printf '  pool: tank\n state: %s\n  scan: %s\nconfig:\n\n' "$state" "$scan"
        printf '\tNAME                                 STATE     READ WRITE CKSUM\n'
        printf '\ttank                                 %s     %s\n' "$state" "$pool"
        printf '\t  ata-ST4000VN006-3CW104_AAAAAAAA  %s\n' "$diskA"
        printf '\t  ata-ST4000VN006-3CW104_BBBBBBBB  ONLINE       0     0     0\n'
        printf '\nerrors: No known data errors\n' ;;
      *) echo "unexpected: zpool $*" >&2; exit 99 ;;
    esac
  '';
in
pkgs.runCommand "check-zfs-health-exporter"
  {
    script = toString service.serviceConfig.ExecStart;
    unitPath = service.environment.PATH;
    nativeBuildInputs = [ pkgs.prometheus.cli ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; cat out metrics/zfs.prom >&2 || true; exit 1; }

    PATH="$unitPath" command -v zpool >/dev/null || fail "the unit cannot find zpool"

    mkdir bin metrics
    ln -s ${zpool} bin/zpool
    run() { CASE="$1" OUTPUT_DIR="$PWD/metrics" PATH="$PWD/bin:$unitPath" "$script" >out 2>&1; }
    has() { grep -qxF "$1" metrics/zfs.prom || fail "$case: no '$1'"; }

    a='pool="tank",device="ata-ST4000VN006-3CW104_AAAAAAAA"'
    b='pool="tank",device="ata-ST4000VN006-3CW104_BBBBBBBB"'

    for case in healthy disk-errors degraded scrubbing; do
      run "$case" || fail "$case: exited non-zero"
      promtool check metrics <metrics/zfs.prom || fail "$case: not valid metrics"
      has "zfs_device_checksum_errors{$b} 0"
      case "$case" in
        healthy)
          has 'zfs_pool_health{pool="tank",state="ONLINE"} 1'
          has "zfs_device_checksum_errors{$a} 0"
          has 'zfs_pool_scrub_errors{pool="tank"} 0'
          grep -qE '^zfs_pool_scrub_age_seconds\{pool="tank"\} -?[0-9]+$' metrics/zfs.prom \
            || fail "no scrub age" ;;
        disk-errors)
          has 'zfs_pool_health{pool="tank",state="ONLINE"} 1'
          has 'zfs_device_checksum_errors{pool="tank",device="tank"} 0'
          has "zfs_device_read_errors{$a} 2"
          has "zfs_device_write_errors{$a} 3"
          has "zfs_device_checksum_errors{$a} 7" ;;
        degraded)
          has 'zfs_pool_health{pool="tank",state="DEGRADED"} 0'
          has 'zfs_pool_state{pool="tank",state="DEGRADED"} 1'
          has 'zfs_device_checksum_errors{pool="tank",device="tank"} 4'
          has "zfs_device_checksum_errors{$a} 12"
          has 'zfs_pool_scrub_errors{pool="tank"} 4' ;;
      esac
      echo "ok: $case"
    done

    # Nothing to report is a failure, and must not leave the last good file.
    for case in no-pool broken status-broken status-unreadable; do
      run healthy || fail "healthy: exited non-zero"
      if run "$case"; then fail "$case: exited 0"; fi
      [ -z "$(ls metrics)" ] || fail "$case: left $(ls metrics)"
      echo "ok: $case fails"
    done

    touch $out
  ''
