# Node vitals

Host-level alerts: reachability, systemd units, disks, memory, CPU,
temperature, reboots. Context: [fleet-map.md](fleet-map.md).

## TargetDown

**Severity:** critical (buzzes) · **Fires when:** Prometheus cannot scrape a
target for 5 minutes. `job="node"` means a host's node_exporter is unreachable

- either the host is down or the network path broke.

### Do now

- Which instance? The alert names it (`homelab01:9100`). If the _host itself_
  is down, everything sourced from it is inhibited - this alert is the one
  thing you get.
- Ping/ssh it: `ssh coryg@<host>`. If ssh works, check the exporter:
  `systemctl status prometheus-node-exporter` and
  `curl -s localhost:9100/metrics | head`.
- Both hosts down at once = power/network event, not two coincidences. Check
  the switch/UPS first.

### Dig deeper

- A host that rebooted into a broken kernel should have been caught by boot
  counting; if you are reading this after a reboot that did not come back,
  it needs hands (or WoL + physical console). `wake-on-lan` is enabled.

### Fix

- Exporter crashed: `systemctl restart prometheus-node-exporter`, then find
  out why from its journal.
- Host down: recover it. There is no remote fix for a dead box in the cupboard.

## SystemdUnitFailed

**Severity:** warning · **Fires when:** any systemd unit has been in failed state for 5+ minutes, or a mount unit has been failing to mount - `activating` or `failed`, in any mix - for 5+ minutes. The unit name is in the notification.

### Do now

- The notification carries the unit's last few journal lines when the
  journal-tail exporter managed to capture them - obvious failures (a
  traceback, a non-zero exit line) often need nothing more than reading the
  alert.
- For full history: `ssh <host> journalctl -u <unit> -n 100` (and
  `systemctl status <unit>` for restart counts). Capture is best-effort: if
  the alert says no output was captured, the unit logged nothing this boot.
- Oneshot units (backups, exporters, garden builds) failing is normal noise;
  long-running services failing is the real signal. The unit name tells you
  which kind. The exception is `postgresqlBackup.service`: nothing else reports
  that database backups have stopped advancing - see [backups.md](backups.md).

### Dig deeper

- `srv-media.mount` failing on homelab01 means homelab02, its pool, or the network between them is down - cross-check ZFS and TargetDown alerts before chasing the mount. It is rarely caught sitting in `failed`: the containers that bind `/srv/media` retry it every few seconds, so it spends most of its time `activating` until its 30s mount timeout. It recovers by itself: the automount stays armed and retries on the next access, and those containers wait for it rather than starting without it (their units sit in `activating`, logging `not NFS-mounted`, and page as `ContainerStuckStarting` after 15 minutes).
- `srv-media.automount` failed is not meant to happen any more (the mount has no start limit). If it does, the media tree is the bare local directory: `systemctl reset-failed srv-media.automount srv-media.mount && systemctl start srv-media.automount`, then restart every container that binds `/srv/media` - a running container keeps the bind it started with. They are exactly the units that want the mount: `systemctl restart $(systemctl list-dependencies --reverse --plain srv-media.mount | grep -o 'podman-.*[.]service')`.
- If a unit failed during last night's upgrade window, read
  [deployment.md](deployment.md) first.

### Fix

- `systemctl restart <unit>` for transient failures; something deterministic
  (config error, missing file) needs the repo fixed and redeployed.

## DiskSpaceLow / DiskSpaceCritical

**Severity:** warning / critical · **Fires when:** a filesystem drops under
10% free (critical under 5%). Only one fires at a time - the critical inhibits
the warning.

### Do now

- `ssh <host> df -h | grep -v tmpfs`
- Biggest offenders: `du -x --max-depth=2 / 2>/dev/null | sort -h | tail -20`

### Dig deeper

- homelab01: `/srv/media` fills via NFS (downloads land there), Jellyfin
  transcodes live under `/var/lib/jellyfin/transcodes` (excluded from backup,
  safe to clear), nix store grows until weekly GC.
- `/nix/store`: `nix-collect-garbage -d` reclaims old generations; the fleet
  GCs weekly (`--delete-older-than 14d`) so chronic growth means something
  new is big.

### Fix

- Clear transcodes/regenerables first. Deleting media is a decision, not an
  emergency response - critical gives you ~hours, not seconds, on these pool
  sizes.
- Chronic: grow the pool or add exclusion/cleanup; do not just delete.

## DiskSmartUnhealthy

**Severity:** critical (buzzes) · **Fires when:** SMART reports a disk not
healthy. This is hardware telling you it is dying.

### Do now

- `ssh homelab02 sudo smartctl -a /dev/<device> | grep -E "overall|Reallocated|Pending"`
  (pool disks are on homelab02; the alert names device and instance).
- Identify which pool member: `zpool status tank`.

### Fix

- Have a spare 4TB on hand before touching anything (the pool is a mirror of
  two - one more failure during replacement loses data).
- Replace the disk, then `zpool replace tank <old> <new>`; resilver takes
  hours. Order the replacement same-day, run it when convenient - degraded is
  survivable, degraded-then-failed is not.

## HighMemoryUsage / HighCpuUsage

**Severity:** warning · **Fires when:** memory >90% for 10m and swap, where the host has any, is also >80% full (high RAM alone is the ZFS ARC on homelab02); CPU >95% for 30m (deliberately tolerant of transcoding).

### Do now

- `ssh <host>` then `systemd-cgtop -m` (or htop). Memory pressure with swap
  churning shows here long before OOM kills.
- CPU on homelab01 in the evening is probably Jellyfin transcoding - check
  active streams before treating it as a fault.

### Fix

- Identify the service, decide: restart, tune, or accept. A runaway container
  is `podman restart <name>`; a genuinely leaky service is an upstream issue
  to file.

## HighDriveTemperature / HighSystemTemperature

**Severity:** warning · **Fires when:** a drive has been at or past its rated
operating limit for 10m (the limit the NVMe drive reports, or 60C for SATA
drives, which report none), or an hwmon sensor exceeds 90C for 5m.

### Do now

- Drives: `smartctl -A /dev/<device> | grep Temperature`. Systems: `sensors`.
- Both boxes are SFF desktops in a cupboard - airflow and dust are the usual
  answers. Summer in Perth matters.

### Fix

- Clean filters/fans, check the cupboard isn't closed up, verify the fan
  curve. A drive at its limit throttles and wears faster - fix the airflow
  before the next hot spell rather than waiting this one out.

## UnexpectedReboot

**Severity:** info · **Fires when:** a host booted within the last 10 minutes
and the boot happened outside the 04:00-05:00 maintenance window.

### Do now

- `ssh <host> uptime && last reboot | head -3`. Was it you? Did fwupd apply
  firmware? Did the power blink?
- Check why it went down: `journalctl --list-boots`, previous boot's tail
  (`journalctl -b -1 -n 50`) if it did not shut down cleanly.

### Fix

- Unexplained = watch it. One clean surprise reboot is data, not an incident;
  a pattern is hardware (PSU/RAM) and deserves a scheduled downtime.
