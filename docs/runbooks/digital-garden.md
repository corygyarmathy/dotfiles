# Digital garden

The garden is a published subset of the Obsidian vault, rebuilt on vault
changes and served by homelab01. Two failure modes hide behind a healthy
200: the builder failing (site ages silently) and sync stopping delivering
(same effect, different layer). Each has a positive-signal alert for exactly
that reason, and a third alert covers the sync signal itself going missing. See the comments in `alert-rules.yml` for the full story.

## DigitalGardenBuildFailed

**Severity:** warning · **Fires when:** `digital-garden-build.service` has
been failing 15+ minutes - Caddy keeps serving the last good build meanwhile.

### Do now

- `ssh homelab01 journalctl -u digital-garden-build -n 100`
- Usually a renderer error from specific note content (a construct the parser
  chokes on). The log names the offending file.

### Fix

- Fix or temporarily unpublish (`publish: false`) the offending note; if it
  was a legitimate content pattern, that is a bug to fix in the
  [garden repository](https://github.com/corygyarmathy/digital-garden), which
  holds the filter and the renderer. The fix arrives with the next nightly
  `flake-update`; run that workflow by hand if it cannot wait.

## DigitalGardenSyncStale

**Severity:** warning · **Fires when:** no completed sync cycle logged for
6+ hours - the site serves its last good build while edits pile up unpushed.

### Do now

- `ssh homelab01 journalctl -u digital-garden-sync -n 100` -
  `obsidian-headless` logs "Fully synced" per completed cycle; its absence
  plus errors here says why.
- Auth token expiry (Obsidian account) and network are the usual suspects.

### Fix

- Re-auth if the token expired; restart the unit after fixing the cause.
- Confirm recovery by watching one "Fully synced" then a successful build.

## DigitalGardenSyncHealthUnknown

**Severity:** warning · **Fires when:** the exporter has found no completed
sync in the `obsidian-headless` log for 30+ minutes. Sync may be fine, but
`DigitalGardenSyncStale` cannot fire until this is fixed.

### Do now

- `ssh homelab01 journalctl -u digital-garden-sync-health -n 20` - names the
  directory it searched.
- `ssh homelab01 'sudo sh -c "tail -n 20 /var/lib/digital-garden/obsidian/obsidian-headless/sync/*/sync.log"'` -
  a missing file means the log moved or sync was never set up; a log with no
  "Fully synced" lines means the message changed or no cycle has completed.
- `ssh homelab01 journalctl -u digital-garden-sync -n 100` - whether sync
  itself is working.

### Fix

- Log moved or reworded, usually after an `obsidian-headless` update: update
  the path or pattern in `modules/services/digital-garden/lib/sync-health.nix`
  and the fixtures in `checks/digital-garden-sync-health.nix`.
- Sync not completing: follow [DigitalGardenSyncStale](#digitalgardensyncstale).
- Confirm recovery with
  `ssh homelab01 'sudo systemctl start digital-garden-sync-health; cat /var/lib/prometheus-node-exporter/digital_garden_sync.prom'` -
  `digital_garden_sync_health` should read 1.
