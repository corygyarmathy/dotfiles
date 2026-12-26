# ZFS pool

The pool (`tank`) lives on homelab02 only: two 4TB HDDs, each its own
top-level device, mounted at `/srv/media` and exported over NFS to homelab01.
Metrics come from the `zfs-health-exporter` textfile collector. If a
pool-level alert fired alone, its checksum/I/O symptom alerts are inhibited -
by design.

**There is no redundancy.** Data is striped over both disks, so losing either
one probably loses the whole pool. ZFS can detect damage to a file but has no
second copy to repair it from.

**There is no backup either.** `/srv/media` is in no restic job. That is
accepted: it is all media that can be downloaded again. Service state is in
`/srv/arr` on the OS disk, which is backed up (see [backups.md](backups.md)).

## Replacing a disk

This only works while the old disk can still be read, so act on the first
warning. ZFS copies from the old disk to the new one, and both have to be
connected until it finishes. The new disk must be at least as large.

1. `ssh homelab02 zpool status -v tank` names the disk. Match its serial number
   to the label on the drive before unplugging anything.
2. Connect the new disk alongside the old one and find it in
   `/dev/disk/by-id/`.
3. `sudo zpool replace tank <old-device> /dev/disk/by-id/<new-device>`.
   `zpool status tank` shows progress; expect hours. Do not remove the old disk
   until it has gone from that output.
4. `zpool status -v tank` lists any file that could not be read. Delete those
   and download them again, then `sudo zpool clear tank` and
   `sudo zpool scrub tank`.
5. Update the disk IDs in the pool notes in `hosts/homelab02/default.nix`.

If the old disk no longer answers, there is nothing to copy from: see
[ZfsPoolFaulted](#zfspoolfaulted).

## ZfsMetricsMissing

**Severity:** warning · **Fires when:** a host runs the ZFS exporter but has
reported no pool for 10 minutes. No other ZFS alert can fire until it does.

### Do now

- `ssh homelab02 zpool status tank`. "no such pool" means it is not imported:
  `systemctl status zfs-import-tank`, and check both disks are visible in
  `/dev/disk/by-id/`.
- If the pool is fine, the exporter is not:
  `journalctl -u zfs-health-exporter -n 20`. It fails, and removes its old
  metrics, whenever it cannot read the pool.

### Fix

- Pool missing: as [ZfsPoolFaulted](#zfspoolfaulted).
- Output it does not recognise, after a ZFS update: fix the script in
  `modules/services/monitoring/monitoring.nix`.

## ZfsPoolDegraded

**Severity:** critical (buzzes) · **Fires when:** the pool is DEGRADED. With no
redundancy this means a disk has had too many errors but still answers. A disk
that is gone takes the pool down instead.

### Do now

- `ssh homelab02 zpool status -v tank` - it names the disk and why.
- Get a replacement drive of 4TB or more the same day. The disk being readable
  is the only thing keeping the pool alive.
- Copy off anything you would mind downloading again.

### Fix

- [Replace the disk](#replacing-a-disk).
- Afterwards: confirm a scrub passes, and note whether SMART warned first.

## ZfsPoolFaulted

**Severity:** critical · **Fires when:** the pool is FAULTED: a disk is missing
or unreadable. Unless it comes back, the pool is lost.

### Do now

- Stop. Do not run destructive commands. `zpool status -v tank` and
  `sudo zpool import` (if unimported) to see what is visible.
- Check both disks are present: `ls -l /dev/disk/by-id/`. A cable, a port or
  a power event looks the same as a dead disk, and is recoverable. Reseat and
  swap cables before deciding the disk is dead.

### Fix

- Both disks visible again: `sudo zpool clear tank`, or
  `sudo zpool import tank` if it is not imported. Then scrub, and replace the
  disk if it was the cause.
- One disk really dead: the pool cannot be repaired or restored.
    1. Create it again on two good disks with the commands in
       `hosts/homelab02/default.nix`, with the new disk IDs.
    2. `sudo systemctl restart nas-directory-setup` rebuilds the directory tree.
    3. Reboot homelab02, so every service sees the new pool, then download the
       media again.

## ZfsPoolUnhealthy

**Severity:** critical · **Fires when:** the pool reports any state other than
ONLINE that isn't DEGRADED/FAULTED (SUSPENDED, UNAVAIL, REMOVED...).

### Do now

- `ssh homelab02 zpool status -v tank`. SUSPENDED means I/O to the pool has
  stopped, which here can be a single lost disk: check the disk, its cable and
  the controller. The command itself may hang.
- UNAVAIL after a reboot means an import problem: check
  `journalctl -u zfs-import-tank`, and that `/etc/hostid` matches
  (networking.hostId in the config).

### Fix

- SUSPENDED: fix the underlying I/O path, then `sudo zpool clear tank`.
- Disk gone for good: as [ZfsPoolFaulted](#zfspoolfaulted).

## ZfsChecksumErrors / ZfsIOErrors

**Severity:** warning · **Fires when:** a disk, or the pool as a whole, has
checksum or read/write errors. The alert names the device. These are counters
since the last import or `zpool clear` - nonzero is always worth understanding.

### Do now

- `ssh homelab02 zpool status -v tank` shows the counts for each disk, and any
  file that is damaged. ZFS cannot repair those: delete them and download them
  again.
- One disk accumulating errors while the other stays clean = that disk is
  probably failing. Start [DiskSmartUnhealthy](node.md#disksmartunhealthy)
  thinking even if SMART still says healthy.

### Fix

- Errors confined to one disk: check its cable, then
  [replace it](#replacing-a-disk) while it still reads.
- Errors on both / no pattern: cables/controller first, then scrub to force
  full reads: `sudo zpool scrub tank`.
- The alert clears after `sudo zpool clear tank`, which resets the counters.

## ZfsScrubErrors

**Severity:** warning · **Fires when:** the last completed scrub found errors it
could not repair.

### Do now

- Same as ChecksumErrors: `zpool status -v tank` for the per-disk breakdown.
- Scrub runs weekly automatically (Sunday-ish); errors found during scrub with
  no live I/O errors usually mean a marginal disk caught before it died.

### Fix

- As above - errors on a single disk mean replace it. Delete the damaged files
  and download them again; the next clean scrub clears the alert.

## ZfsScrubOverdue

**Severity:** warning · **Fires when:** no completed scrub in 14+ days.

### Do now

- `ssh homelab02 zpool status tank` - was the last scrub interrupted? Did
  autoscrub stop being scheduled?
- Kick one manually: `sudo zpool scrub tank` (it will not slow the box much;
  media serving may stutter slightly).

### Fix

- Recurring overdue = the weekly timer is broken or scrubs keep getting
  interrupted by reboots/upgrades. Fix the schedule, don't just scrub by hand.
