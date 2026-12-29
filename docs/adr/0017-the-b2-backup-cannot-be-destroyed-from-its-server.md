# ADR 0017: The B2 backup cannot be destroyed from its server

- **Status:** Proposed
- **Date:** 2026-12-29
- **Related Artefacts:**
    - Implemented by: `modules/services/backup.nix`, `hosts/homelab01/default.nix`, `hosts/homelab02/default.nix`
    - Checked by: `checks/backup-restore-test.nix`
    - Used by: `docs/runbooks/backups.md`

## Context

Each server gets a further offsite backup, on Backblaze B2. Its purpose is to survive a mistake, a faulty program or an intruder on the server itself. restic runs on that server, so the server has to hold this copy's credentials, and they must not be enough to destroy it.

restic also has to remove old snapshots, or the repository grows without limit. So the credentials cannot simply be refused every removal.

## Decision

The server's B2 key has no right to delete. When that key removes a file, B2 hides it and keeps the contents. A lifecycle rule on the bucket, which the key cannot change, deletes hidden files 90 days later. restic prunes as usual and does not notice the difference.

Ninety days is the time allowed to notice that something is wrong and restore. So that an emptied bucket is noticed, the nightly job never creates this repository: it fails and raises an alert. The repository is created once by hand.

Each server has its own bucket, key and restic password, held only in that server's secrets file. Neither key works on the other's bucket.

The rights to delete files, change the rule and make keys stay with the Backblaze account and are not on any server or in this repository.

## Consequences

**Positive**

- What is removed with a server's key can be restored for 90 days. In a trial against B2, destroying a version, changing the rule, making a key and deleting the bucket were all refused, and snapshots were restored after every file had been hidden.
- The copy can be read from any machine with the bucket's name, a key and the password.

**Negative**

- The protection ends after 90 days. Damage nobody notices by then is permanent.
- Pruned data is stored, and paid for, for 90 days longer.
- Getting hidden files back needs rclone as well as restic, and steps that are not part of an ordinary restore.
- The bucket, its rule and the key are made by hand at Backblaze. No check here would see them change.
- Whoever controls the Backblaze account can still delete everything.

## Alternatives considered

- **Object Lock with a retention period.** Not even the account could delete a file early. Rejected because the lock runs from when a file is uploaded, and restic keeps using old files: each one would need its lock renewed for as long as a snapshot refers to it. It is enabled on the buckets with no retention set, so it can still be adopted.
- **A key that cannot remove at all, with pruning done from elsewhere.** Rejected because another machine would have to hold the stronger key and run on a schedule.
- **One password and key for both servers.** Fewer secrets to keep. Rejected because this copy is meant to be independent for each server.
