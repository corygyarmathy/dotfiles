# The sync-health exporter parses obsidian-headless's sync.log for the last
# "Fully synced" timestamp. Its whole purpose is a positive signal for "sync is
# still working", and its characteristic failure is silent: if the log format
# moves under us (a proprietary, auto-updating package), the exporter finds
# no timestamp to export and DigitalGardenSyncStale has nothing to evaluate. This
# check runs the real script against a fixture, so a break in its parsing, or in
# the health gauge that reports finding nothing, fails here rather than in
# production.
{ pkgs, lib }:
let
  syncHealth = import ../modules/services/digital-garden/lib/sync-health.nix {
    inherit pkgs lib;
    stateDir = "/var/lib/digital-garden";
    hostName = "test";
  };

  # The last "Fully synced" line is 2026-08-01T00:00:01Z.
  logWithSync = pkgs.writeText "sync.log" ''
    [2026-08-01T00:00:00.000Z] Downloading notes/a.md
    [2026-08-01T00:00:01.000Z] Fully synced
    [2026-08-02T00:00:00.000Z] Waiting to connect to server
  '';

  # Newer than logWithSync, for the "newest vault wins" case.
  logNewer = pkgs.writeText "sync.log" ''
    [2026-08-03T00:00:00.000Z] Fully synced
  '';

  # No "Fully synced" line at all.
  logNoSync = pkgs.writeText "sync.log" ''
    [2026-08-01T00:00:00.000Z] Waiting to connect to server
  '';
in
pkgs.runCommand "check-digital-garden-sync-health"
  {
    nativeBuildInputs = [ syncHealth ];
  }
  ''
    set -euo pipefail
    fixture=$(mktemp -d)
    metrics=$(mktemp -d)
    metric="$metrics/digital_garden_sync.prom"

    expect_health() {
      grep -qxF "digital_garden_sync_health{host=\"test\"} $2" "$metric" \
        || { echo "$1: expected health $2" >&2; cat "$metric" >&2; exit 1; }
    }
    expect_no_timestamp() {
      ! grep -q '^digital_garden_sync_last_ok_timestamp_seconds' "$metric" \
        || { echo "$1: expected no timestamp" >&2; cat "$metric" >&2; exit 1; }
    }

    # The exporter globs <syncDir>/*/sync.log, mirroring the real layout
    # <stateDir>/obsidian/obsidian-headless/sync/<vaultId>/sync.log.
    # Case 1: a "Fully synced" line becomes a metric with the right epoch.
    mkdir -p "$fixture/sync/vault-abc"
    cp ${logWithSync} "$fixture/sync/vault-abc/sync.log"
    DIGITAL_GARDEN_SYNC_DIR="$fixture/sync" DIGITAL_GARDEN_METRICS_DIR="$metrics" digital-garden-sync-health
    expected=$(date -d '2026-08-01T00:00:01.000Z' +%s)
    got=$(sed -nE 's/^digital_garden_sync_last_ok_timestamp_seconds\{host="test"\} ([0-9]+)$/\1/p' "$metric")
    test "$got" = "$expected" || { echo "case 1: expected $expected, got '$got'" >&2; exit 1; }
    expect_health "case 1" 1

    # Case 2: the newest "Fully synced" across vaults wins.
    mkdir -p "$fixture/sync/vault-newer"
    cp ${logNewer} "$fixture/sync/vault-newer/sync.log"
    DIGITAL_GARDEN_SYNC_DIR="$fixture/sync" DIGITAL_GARDEN_METRICS_DIR="$metrics" digital-garden-sync-health
    expected=$(date -d '2026-08-03T00:00:00.000Z' +%s)
    got=$(sed -nE 's/^digital_garden_sync_last_ok_timestamp_seconds\{host="test"\} ([0-9]+)$/\1/p' "$metric")
    test "$got" = "$expected" || { echo "case 2: expected $expected, got '$got'" >&2; exit 1; }
    expect_health "case 2" 1

    # Case 3: no "Fully synced" line -> health 0, and the timestamp the last
    # run exported is gone rather than left behind.
    rm -rf "$fixture"
    mkdir -p "$fixture/sync/vault-abc"
    cp ${logNoSync} "$fixture/sync/vault-abc/sync.log"
    DIGITAL_GARDEN_SYNC_DIR="$fixture/sync" DIGITAL_GARDEN_METRICS_DIR="$metrics" digital-garden-sync-health
    expect_health "case 3" 0
    expect_no_timestamp "case 3"

    # Case 4: no sync log directory at all, on a host with no metrics yet.
    rm -rf "$fixture" "$metrics"
    DIGITAL_GARDEN_SYNC_DIR="$fixture/sync" DIGITAL_GARDEN_METRICS_DIR="$metrics" digital-garden-sync-health
    expect_health "case 4" 0
    expect_no_timestamp "case 4"

    touch "$out"
  ''
