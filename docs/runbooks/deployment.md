# Deployment pipeline

Both servers follow the promoted `deploy` ref nightly (ADR 0001): CI builds
every host and runs the VM-test checks before `deploy` moves; upgrades run at
04:00 / 04:15 AWST with reboots confined to 04:00-05:00. Activation
verification (`nixos-upgrade-verify`) checks a generation's critical units
came up healthy after switching; boot counting lets systemd skip a kernel
that repeatedly fails to reach userspace. Rollback-to-previous-generation is
**currently disarmed** on both hosts - verification reports, it does not
revert.

Telemetry lives in the `nixos_deploy_*` / `nixos_verify_*` metrics, visible
on Fleet Overview's "Pipeline health" panel.

## NixosUpgradeFailed

**Severity:** warning · **Fires when:** the `nixos-upgrade.service` unit is
in failed state.

### Do now

- `ssh <host> journalctl -u nixos-upgrade -n 100 --since yesterday`
- Distinguish: build failure (network/nixpkgs), activation failure, or
  post-activation check tripping because some unrelated unit was already
  failing. The service exits non-zero if any unit fails once activation has
  finished - that usually means the new generation activated fine and
  something else is unhappy.

### Fix

- Read which generation is running first:
  `readlink /run/current-system`. Fix forward via the repo; do not hand-rebuild
  over the fleet mechanism unless recovering.

## NixosDeployFailed

**Severity:** warning · **Fires when:** the last upgrade run recorded
failure for 10+ minutes.

### Do now

Same as [NixosUpgradeFailed](#nixosupgradefailed) - they describe the same
event from metric and unit angles.

## NixosDeployStale

**Severity:** warning · **Fires when:** no upgrade run of any outcome has
been recorded in 48 hours. This is the silence-catcher: a stopped timer,
broken network, dead GitHub ref or dead host raises nothing else.

### Do now

- `ssh <host> systemctl list-timers nixos-upgrade*` - when does it say it
  will next run / when did it last fire?
- `systemctl status nixos-upgrade.timer nixos-upgrade.service`
- Can the host reach github.com? `curl -sI https://github.com | head -1`
- Is `deploy` still moving? If YOU paused merges, expect this alert and
  silence it rather than fixing.

## NixosRebootPending

**Severity:** warning · **Fires when:** a generation with a new kernel is
staged but never activated for 26+ hours. The usual cause: the nightly build
ran long enough to miss the 04:00-05:00 reboot window, and nixos-upgrade
reports success while the new kernel waits for the next reboot.

### Do now

- `ssh <host> nixos-version` vs what `deploy` points at; confirm staged vs
  booted kernel: the two `readlink`s from deploy-metrics
  (`/run/booted-system` vs profile).
- Harmless to leave for days UNLESS the staged change matters (security
  fix). Reboot inside the window, or accept until tomorrow night.

### Fix

- Chronic misses mean builds are too slow for the window: widen the window or
  start the upgrade earlier. Change in `hosts/<host>/default.nix`.

## NixosVerifyFailed

**Severity:** critical (buzzes) · **Fires when:** activation verification
found units failing that were not failing before the upgrade - the new
generation came up broken. "Failing" includes units that never reach the
terminal failed state because something keeps retrying them: services stuck
restarting (a container waiting for `/srv/media` shows as
`activating (start-pre)`) and mounts stuck `activating`. A unit that restarts
twice within a minute counts too, even if it shows as `active`. It excludes the
upgrade machinery itself (`nixos-upgrade`, `nixos-upgrade-verify`), whose failures are [NixosDeployFailed](#nixosdeployfailed)'s
business, so a name in the journal is a genuine symptom.

homelab01's media mount and the containers waiting for it do not count while
homelab02's NFS port does not answer: that is homelab02's outage, not the new
generation's fault. If nothing else is wrong, verification gives no verdict and
the hourly recheck decides. The journal says `Left out, waiting for the NFS
server` and names the units. If it says `Cannot tell whether the NFS server is
away`, nothing was left out.

### Do now

- `ssh <host> journalctl -u nixos-upgrade-verify.service` - it names the
  failing units.
- Is the host serving? Fleet Overview probe table + tunnel connections answer
  faster than ssh.
- Check whether this generation was applied by hand
  (`nixos_verify_manual_generation` metric / verify journal): hand-applied
  generations are judged but never rolled back.

### Fix

- Identify the failing unit, fix in repo, push through the normal gate. The
  previous generation is still fine to fall back to manually
  (`sudo /nix/var/nix/profiles/system-<n>-link/bin/switch-to-configuration switch`)
  if the breakage is urgent and the fix is not.

## NixosRollbackFailed

**Severity:** critical · **Fires when:** verification decided to revert and
could not complete the revert. Currently disarmed rollback means this should
not fire; if it does, someone armed rollback and it misfired - treat as the
most serious deployment alert there is.

### Do now

- `journalctl -u nixos-upgrade-verify.service`. The alert text distinguishes
  failed-generation-still-running (act now) from services-reverted-but-
  bootloader-not (fix before next reboot).

## NixosVerifyStale

**Severity:** warning · **Fires when:** the running generation was staged over
6 hours after the last recorded verdict, and still has none 90 minutes later.
Either verification stopped running, or on homelab01 it is withholding a verdict
because homelab02's NFS server does not answer. Absence of verify failures means
nothing without a verdict; that is why this exists.

### Do now

- `ssh <host> journalctl -u nixos-upgrade-verify.service`. If it says `No
verdict while the NFS server is away`, check whether homelab02 is really down
  (`TargetDown`, or ssh to it). If it is, bring it back and the next hourly
  recheck gives the verdict.
- If homelab02 is up and other machines reach it, homelab01's own path to it is
  broken. Verification cannot tell that apart from an outage, so suspect the new
  generation: compare its network and firewall changes, and go back to the
  previous one if needed (see [NixosVerifyFailed](#nixosverifyfailed)).
- Otherwise `systemctl status nixos-upgrade-verify.timer`.
- Hand-applied generations are now re-checked on a schedule, so a manual
  rebuild should NOT cause this anymore - if it does, the recheck timer is
  the thing that broke.

## NixosRolledBack

**Severity:** critical · **Fires when:** a host actually reverted itself to
its previous generation. Like RollbackFailed: impossible while rollback is
disarmed, so firing means rollback got armed and worked - the host is running
older code than `deploy` and will be offered the same revision again tonight.

### Do now

- Find WHY verification rejected it (verify journal), fix forward in the repo,
  and make sure the fix reaches `master` + promotion BEFORE tonight's run or
  the host will bounce between generations nightly.
