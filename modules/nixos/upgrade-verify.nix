# modules/nixos/upgrade-verify.nix
#
# Health-gated activation: check that a newly activated generation actually
# came up, and put the previous one back if it did not.
#
# Item 3 of docs/plans/deployment-hardening.md. Boot counting handles a
# generation that will not boot; this handles one that boots and then fails to
# bring its services up, which is the failure class this homelab actually
# experiences (ADR 0002).
#
# ---------------------------------------------------------------------------
# Why this is not an ExecStartPost on nixos-upgrade
# ---------------------------------------------------------------------------
#
# The plan sketched verification as an ExecStartPost. That is wrong for the
# path that matters. `system.autoUpgrade` with allowReboot runs
# `nixos-rebuild boot` and then branches three ways:
#
#   kernel unchanged            -> `nixos-rebuild switch` inside the unit
#   kernel changed, in window   -> `shutdown -r +1`, activation at next boot
#   kernel changed, out of it   -> nothing activates at all
#
# `shutdown -r +1` returns immediately, so an ExecStartPost fires while the old
# generation is still running and would happily bless the system on its way
# out - and would never see the one that lands. Nightly lock bumps change the
# kernel often, so that is the common case, not the corner.
#
# So verification is anchored on the generation instead of on the trigger: it
# records the store path it last blessed, and does nothing unless the running
# system differs from it. That single rule covers all three branches. The unit
# is started from two places, and either one arriving first is fine:
#
#   - a timer at boot, for the reboot path, which also re-checks on a schedule
#     (`recheckSchedule`) so that a generation nothing thought to announce is
#     still eventually judged
#   - nixos-upgrade's ExecStopPost, for the same-unit switch path (where it is
#     a no-op in the other two branches, because the running system has not
#     changed)
#
# ExecStopPost rather than ExecStartPost, because systemd skips ExecStartPost
# when ExecStart fails - which used to skip verification in precisely the case
# it is most wanted. `nixos-rebuild switch` exits non-zero if any unit is
# failing once activation has finished, so a failed nixos-upgrade quite often
# means "the new generation is live and something on it is unhappy", which is
# the judgement this module exists to make. Trusting the trigger's exit code
# would also undo the point of anchoring on the generation.
#
# The timer exists rather than `wantedBy = multi-user.target` because
# `systemctl is-system-running --wait` blocks until startup completes. A unit
# inside the boot transaction waiting for the boot transaction is a deadlock.
#
# ---------------------------------------------------------------------------
# Being conservative about what counts as failure
# ---------------------------------------------------------------------------
#
# A rollback loop is worse than the degradation it protects against, and the
# obvious implementation - roll back whenever `is-system-running` says
# `degraded` - has an obvious false positive: a host that was already degraded
# before the upgrade would revert every generation it was ever offered, for a
# reason that has nothing to do with the new one.
#
# So nixos-upgrade records the set of failing units *before* it does anything,
# and verification only counts units that were not already failing. Both sides
# use the same `failingUnits` script: a state only the verdict counted would
# turn every unit already in it into a new failure. Three more
# guards on top of that:
#
#   - no baseline, or one older than `baselineMaxAge`, means report but never
#     roll back, since a new failure cannot be told from an old one.
#   - no rollback for a generation nixos-upgrade did not stage. See below.
#   - no rollback within `rollbackCooldown` of the last one, so a bad revision
#     that keeps being re-offered flaps once a night rather than in a loop.
#   - no rollback if the profile has no previous generation to return to.
#
# Two more things count, or do not count, as failure - both learned from the
# night of 2026-08-26, when an upgrade introduced alertmanager-ntfy onto a
# port gluetun already held and every guard misfired at once:
#
#   - A unit stuck restarting counts as failing. One with Restart= configured
#     whose restarts stay slower than its start limit never reaches the
#     terminal "failed" state, so it is invisible to list-units --failed
#     forever; that unit looped six thousand times while verification looked
#     straight through it. `failingUnits` says how such a unit is recognised.
#   - The machinery's own units do not count against the generation.
#     nixos-upgrade enters the failed state before the ExecStopPost that
#     triggers verification whenever the run fails for any reason, so counting
#     it let a plumbing failure (the switch reporting the crash-looping bridge)
#     be diagnosed as "the new generation came up broken" - the wrong unit
#     named, and on a rollback-armed host a healthy generation reverted.
#
# `rollback.enable` is off by default. The failure mode of this module is
# reverting a healthy server, and the honest way to find that out is to watch
# it decide for a few weeks before letting it act.
#
# ---------------------------------------------------------------------------
# An NFS server that is away
# ---------------------------------------------------------------------------
#
# Containers that bind an NFS mount wait for it (media-stack.nix), so if the
# server goes away while this host switches, they are new failures the
# generation did not cause (#573). The baseline cannot help: they were running
# when it was taken. So while the server does not answer, the units in
# `nfs.units` are left out, and a generation with nothing else wrong gets no
# verdict at all: not recorded as good, no metrics written, and the next
# recheck judges it.
#
#   - Only waiting is left out. A listed service that reached `failed` got past
#     its guard and counts, as does every unit not listed.
#   - A listed service that is merely still starting withholds the verdict too.
#     If the server vanishes from under a live mount, the guard passes and
#     podman hangs, without ever restarting, so nothing reads as failing.
#   - The probe has to show that the server is away. Any error it does not
#     recognise, including having no route at all, leaves nothing out.
#   - It is asked before settling and again after. A server that returned in
#     between leaves units that have not caught up yet.
#
# A generation that breaks only this host's own path to the server looks the
# same from here and gets no verdict either. SystemdUnitFailed (the mount),
# ContainerStuckStarting and NixosVerifyStale report that one.
#
# ---------------------------------------------------------------------------
# Verifying by hand-applied generations, without fighting the person
# ---------------------------------------------------------------------------
#
# Verification runs on whatever is booted, so a hand-run `nixos-rebuild switch`
# gets judged too. That is wanted - it is a generation nothing else checks -
# but it must never be reverted. Automatic rollback is worth having because
# nobody is watching at 04:00; someone at a terminal mid-troubleshooting has
# more context than this script does, and taking their work away is worse than
# the degradation it would be protecting against.
#
# `baselineMaxAge` was once assumed to cover this. It does not: the baseline is
# written by nixos-upgrade's ExecStartPre, so switching by hand at 08:00 after
# an 04:00 upgrade leaves a baseline four hours old and comfortably inside the
# limit. Rebooting to test a change - an ordinary thing to do while debugging -
# then fires the OnBootSec trigger straight into an armed rollback.
#
# So rollback is gated on provenance rather than on the trigger or the clock:
# nixos-upgrade records the generation it staged, and rollback is refused
# unless that is what is running. It falls out of the profile symlink, which
# nixos-upgrade already sets in both its `boot` and `switch` branches, so there
# is no new lifecycle to keep honest. A missing record means refuse, which is
# also what a freshly deployed host sees.
#
# It is worth being clear about what this gives up: a generation applied by
# hand and then abandoned is never reverted automatically. That is the intended
# reading - a human touched it, so a human owns it - and `nixos_verify_result`
# still alerts either way. It also makes rollback structurally non-recursive,
# since the generation reverted *to* was never the staged one, which the
# cooldown previously handled more bluntly.
#
# Provenance is also what makes `recheckSchedule` safe to have. Verification
# used to run only when something announced a change, so a generation that
# arrived quietly was never judged; re-checking on a schedule closes that, but
# only became reasonable once a periodic firing could no longer revert
# somebody's afternoon. What is left is bounded by `baselineMaxAge` doing the
# job it was always meant to do: rollback needs evidence contemporary with the
# upgrade, so a scheduled run can only act inside that window, and reports for
# the rest of the generation's life.
#
# ---------------------------------------------------------------------------
# What it cannot do
# ---------------------------------------------------------------------------
#
# Verification runs on the host, so a machine that has lost its network still
# believes it is fine - and it is, locally. That is item 6's problem
# (`deploy-rs` with magicRollback, which waits for the *deployer* to reconnect)
# and is not addressed here.
#
# A rollback is judged by what ends up running, not by what
# switch-to-configuration returned. That script installs the bootloader before
# it activates anything, so a bootloader failure leaves the profile moved and
# nothing else - and its exit code is useless as a success signal in the other
# direction too, since it returns non-zero whenever a unit is failing after
# activation, which is the state every rollback starts from by definition.
# `nixos_verify_rollback_failed` carries the difference between "the old
# generation is running again" and "the profile moved and nothing happened".
#
# The rollback is deliberately services-only: the previous generation is made
# current and made the boot default, but nothing reboots. After a kernel-
# changing upgrade that means the new kernel keeps running under the old
# userland until the next reboot. Rebooting automatically off the back of a
# health check is the one ingredient a rollback loop needs, and boot counting
# does not help there - these generations boot fine, they just come up broken.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.upgrade-verify;

  # Same literal as monitoring.nix and deploy-metrics.nix, which both hardcode
  # it. Worth an option the day it needs to move, not before.
  metricsDir = "/var/lib/prometheus-node-exporter";
  metricsFile = "${metricsDir}/nixos_verify.prom";

  stateDir = "/var/lib/nixos-deploy";
  verifiedFile = "${stateDir}/verified-system";
  baselineFile = "${stateDir}/failed-units-baseline";
  rollbackStamp = "${stateDir}/last-rollback";
  stagedFile = "${stateDir}/automation-staged";

  host = config.networking.hostName;

  # The units that are failing right now, one per line and sorted for comm.
  #
  # `failed` alone misses a unit that keeps being retried, which stays in
  # `activating` for as long as the retries last. `activating` alone is too
  # broad: a oneshot is in it for as long as it runs, so a backup or a garbage
  # collection would read as stuck. What counts from `activating` is:
  #
  #   - a unit waiting for its next restart (auto-restart).
  #   - a unit systemd has already restarted (NRestarts). A container guarded
  #     on the NFS mount (media-stack.nix) spends a minute of every attempt in
  #     start-pre and 100ms in auto-restart, so the substate alone almost never
  #     shows it. The count is reset by an explicit start, not by a retry.
  #   - a mount. One behind an automount that something keeps touching swings
  #     between activating and failed, and has no restart count to read.
  #
  # The same unit passes through `deactivating` between a failed attempt and the
  # next, for as long as its ExecStopPost takes: half a second for a container.
  # Missing it there would be missing it altogether, so that state is read the
  # same way.
  #
  # No state shows a unit that gets as far as running before it dies: it is
  # `active` for part of every attempt, and looks healthy then. So the restart
  # counts are also read twice, `restartWatchSeconds` apart. Two restarts in
  # between is a loop; one may be the attempt that worked, such as a container
  # whose NFS server has just come back. The total says nothing by itself, since
  # it keeps counting restarts the unit has long recovered from.
  #
  # One list-units call for all states, so a unit moving between them cannot
  # fall in the gap between them.
  failingUnits = pkgs.writeShellScript "nixos-failing-units" ''
    set -uo pipefail

    # "<unit> <restarts>" for every loaded service.
    restart_counts() {
      ${pkgs.systemd}/bin/systemctl show --property=Id,NRestarts -- '*.service' \
        | ${pkgs.gawk}/bin/awk -F= '
            $1 == "Id" { id = $2 }
            $1 == "NRestarts" { n = $2 }
            $0 == "" { if (id != "") print id, n + 0; id = ""; n = 0 }
            END { if (id != "") print id, n + 0 }
          '
    }

    declare -A before
    while read -r unit restarts; do
      before["$unit"]="$restarts"
    done < <(restart_counts)
    ${pkgs.coreutils}/bin/sleep ${toString cfg.restartWatchSeconds}

    {
      while read -r unit restarts; do
        if [ "$((restarts - ''${before["$unit"]:-0}))" -ge 2 ]; then
          printf '%s\n' "$unit"
        fi
      done < <(restart_counts)

      ${pkgs.systemd}/bin/systemctl list-units --state=failed,activating,deactivating --plain --no-legend --no-pager \
        | while read -r unit _load active sub _; do
          case "$active:$sub:$unit" in
            failed:* | activating:auto-restart*:* | activating:*.mount) ;;
            *)
              restarts="$(${pkgs.systemd}/bin/systemctl show --property=NRestarts --value -- "$unit")"
              [ "''${restarts:-0}" -gt 0 ] || continue
              ;;
          esac
          printf '%s\n' "$unit"
        done
    } | ${pkgs.coreutils}/bin/sort -u
  '';

  # Exits 0 only if the NFS server is known to be away: nothing answers on its
  # port. The name is resolved first because a lookup that hangs would
  # otherwise be indistinguishable from a server that does.
  nfsAway = pkgs.writeShellScript "nixos-verify-nfs-away" ''
    set -uo pipefail
    export LC_ALL=C
    server=${lib.escapeShellArg (toString cfg.nfs.server)}
    if ! ${pkgs.coreutils}/bin/timeout 10 ${pkgs.getent}/bin/getent ahosts "$server" >/dev/null; then
      echo "Cannot tell whether the NFS server is away: $server does not resolve." >&2
      exit 1
    fi
    error="$(${pkgs.coreutils}/bin/timeout 10 ${pkgs.runtimeShell} -c ': 3<>"/dev/tcp/$1/2049"' _ "$server" 2>&1)"
    code=$?
    case "$code:$error" in
      0:*) exit 1 ;;
      124:* | 1:*"Connection refused"* | 1:*"Connection timed out"* | 1:*"No route to host"*)
        echo "The NFS server $server does not answer."
        exit 0
        ;;
      *)
        echo "Cannot tell whether the NFS server is away (exit $code): $error" >&2
        exit 1
        ;;
    esac
  '';

  # Snapshot the units that are already failing, before the upgrade touches
  # anything. Written even when empty - an empty baseline is a real answer and
  # a missing one is not.
  baselineScript = pkgs.writeShellScript "nixos-upgrade-baseline" ''
    set -uo pipefail
    mkdir -p "${stateDir}"
    ${failingUnits} > "${baselineFile}.tmp"
    mv "${baselineFile}.tmp" "${baselineFile}"
  '';

  # What nixos-upgrade staged, read off the profile symlink it just set. Run
  # from ExecStopPost so it records on both outcomes, and so the `boot` branch
  # is captured before the reboot that activates it.
  stagedScript = pkgs.writeShellScript "nixos-upgrade-record-staged" ''
    set -uo pipefail
    mkdir -p "${stateDir}"
    readlink -f /nix/var/nix/profiles/system > "${stagedFile}.tmp"
    mv "${stagedFile}.tmp" "${stagedFile}"
  '';

  verifyScript = pkgs.writeShellScript "nixos-upgrade-verify" ''
    set -uo pipefail

    mkdir -p "${stateDir}" "${metricsDir}"

    # Set only by the rollback path below, but written on every run so the
    # gauge is never stale from a previous verification.
    rollback_failed=0

    current="$(readlink -f /run/current-system)"

    # The whole trigger story collapses into this comparison. Anything already
    # blessed - including the generation we rolled back to - is not our
    # business, so both triggers can fire freely.
    if [ -r "${verifiedFile}" ] && [ "$current" = "$(cat "${verifiedFile}")" ]; then
      echo "Generation already verified: $current"
      exit 0
    fi

    echo "Verifying generation: $current"

    # Provenance, not trigger: rollback is refused below for anything
    # nixos-upgrade did not stage. A missing record refuses too, which is what
    # a host that has not upgraded since this landed will see.
    if [ -r "${stagedFile}" ] && [ "$current" = "$(cat "${stagedFile}")" ]; then
      manual=0
    else
      manual=1
      echo "Not the generation nixos-upgrade staged; this one was applied by hand."
    fi

    nfs_away=0
    ${lib.optionalString (cfg.nfs.server != null) ''
      if ${nfsAway}; then nfs_away=1; fi
    ''}

    # Let units that are going to fail get on with failing. A switch returns as
    # soon as systemd has accepted the jobs, not when they have settled.
    sleep ${toString cfg.settleSeconds}

    # Blocks until systemd leaves the `starting` state, which after a reboot is
    # the thing actually worth waiting for. Its exit code is deliberately not
    # the verdict - `degraded` is the input to the comparison below, not the
    # conclusion.
    state="$(timeout ${toString cfg.settleTimeoutSeconds} \
      ${pkgs.systemd}/bin/systemctl is-system-running --wait 2>/dev/null || true)"
    echo "systemd reports: ''${state:-unknown}"

    now="$(date +%s)"

    ${failingUnits} > "${stateDir}/failed-units-now"
    ${lib.optionalString (cfg.nfs.server != null) ''
      if [ "$nfs_away" = 0 ] && ${nfsAway}; then nfs_away=1; fi
    ''}

    # Units owned by this machinery rather than by the generation being
    # judged. nixos-upgrade enters the failed state *before* its ExecStopPost
    # triggers verification whenever the run fails for any reason - including
    # reasons that say nothing about the generation, like a switch returning
    # non-zero for a unit that has since recovered. Counting it makes every
    # plumbing failure read as "the new generation came up broken", which is
    # both the wrong diagnosis at 04:00 and, on a host where rollback is ever
    # armed, a healthy generation reverted. Its failures are NixosDeployFailed
    # and NixosUpgradeFailed's business. nixos-upgrade-verify is excluded for
    # the symmetric reason - it fails as a consequence of its own verdict -
    # and excluding it masks nothing, since each run judges afresh.
    machinery_re='^(nixos-upgrade|nixos-upgrade-verify)\.service$'

    # Only units that were not already broken before the upgrade started.
    if [ -r "${baselineFile}" ]; then
      new_failures="$({ comm -23 "${stateDir}/failed-units-now" "${baselineFile}" | grep -Ev -e "$machinery_re"; } | tr '\n' ' ')"
      baseline_age="$(( now - $(stat -c %Y "${baselineFile}") ))"
    else
      new_failures="$(grep -Ev -e "$machinery_re" "${stateDir}/failed-units-now" | tr '\n' ' ')"
      baseline_age=-1
    fi

    # Units this host cannot be considered well without, whether or not they
    # show up as `failed` - an inactive unit is not a failed one, and a service
    # that never started is exactly the failure being looked for.
    down_critical=""
    ${lib.optionalString (cfg.criticalUnits != [ ]) ''
      for unit in ${lib.escapeShellArgs cfg.criticalUnits}; do
        if ! ${pkgs.systemd}/bin/systemctl is-active --quiet "$unit"; then
          down_critical="$down_critical $unit"
        fi
      done
    ''}

    # Units held up by an NFS server that is away. See the header.
    waiting=""
    if [ "$nfs_away" = 1 ]; then
      for unit in ${lib.escapeShellArgs cfg.nfs.units}; do
        state="$(${pkgs.systemd}/bin/systemctl show --property=ActiveState --value -- "$unit")"
        case "$state:$unit" in
          # A mount swings between the two; a service in `failed` stopped waiting.
          activating:* | deactivating:* | failed:*.mount) ;;
          *) continue ;;
        esac
        # Already so before the upgrade, so the baseline accounts for it.
        if [ -r "${baselineFile}" ] && grep -qxF -e "$unit" "${baselineFile}"; then
          continue
        fi
        waiting="$waiting $unit"
      done
    fi

    problems=""
    for unit in $new_failures $down_critical; do
      case "$waiting " in
        *" $unit "*) ;;
        *) problems="$problems $unit" ;;
      esac
    done

    if [ -n "$waiting" ]; then
      echo "Left out, waiting for the NFS server:$waiting"
    fi

    write_metrics() {
      tmp="${metricsFile}.tmp"
      cat > "$tmp" <<EOF
    # HELP nixos_verify_result Whether the last activation verification passed (1=pass, 0=fail)
    # TYPE nixos_verify_result gauge
    nixos_verify_result{host="${host}"} $1
    # HELP nixos_verify_timestamp_seconds Unix timestamp of the last activation verification
    # TYPE nixos_verify_timestamp_seconds gauge
    nixos_verify_timestamp_seconds{host="${host}"} $now
    # HELP nixos_verify_rolled_back Whether the last verification ended in a rollback (1=yes)
    # TYPE nixos_verify_rolled_back gauge
    nixos_verify_rolled_back{host="${host}"} $2
    # HELP nixos_verify_manual_generation Whether the verified generation was applied by hand rather than staged by nixos-upgrade (1=manual, and so exempt from rollback)
    # TYPE nixos_verify_manual_generation gauge
    nixos_verify_manual_generation{host="${host}"} $manual
    # HELP nixos_verify_rollback_failed Whether a rollback was attempted and did not fully take effect (1=yes)
    # TYPE nixos_verify_rollback_failed gauge
    nixos_verify_rollback_failed{host="${host}"} $rollback_failed
    EOF
      if [ -r "${rollbackStamp}" ]; then
        cat >> "$tmp" <<EOF
    # HELP nixos_verify_rollback_timestamp_seconds Unix timestamp of the last automatic rollback
    # TYPE nixos_verify_rollback_timestamp_seconds gauge
    nixos_verify_rollback_timestamp_seconds{host="${host}"} $(cat "${rollbackStamp}")
    EOF
      fi
      # node_exporter reads this directory continuously; a half-written file is
      # a parse error rather than a missing metric.
      mv "$tmp" "${metricsFile}"
    }

    if [ -z "$problems" ] && [ -n "$waiting" ]; then
      echo "No verdict while the NFS server is away; the next recheck decides."
      exit 0
    fi

    if [ -z "$problems" ]; then
      echo "$current" > "${verifiedFile}"
      write_metrics 1 0
      echo "Verification passed."
      exit 0
    fi

    echo "Verification FAILED. Units not accounted for by the pre-upgrade baseline:$problems" >&2

    # ------------------------------------------------------------------------
    # Everything below decides whether to act on that, and each `exit 1` is a
    # deliberate refusal, not an error - the alert has already been armed by
    # write_metrics.
    # ------------------------------------------------------------------------

    ${
      if !cfg.rollback.enable then
        ''
          write_metrics 0 0
          echo "Rollback is disabled (cg.upgrade-verify.rollback.enable); reporting only." >&2
          exit 1
        ''
      else
        ''
          if [ "$manual" = 1 ]; then
            write_metrics 0 0
            echo "This generation was applied by hand, not staged by nixos-upgrade; reporting only. Reverting someone's work mid-troubleshooting is not this script's call." >&2
            exit 1
          fi

          if [ "$baseline_age" -lt 0 ]; then
            write_metrics 0 0
            echo "No pre-upgrade baseline, so these failures cannot be attributed to this generation; refusing to roll back." >&2
            exit 1
          fi

          if [ "$baseline_age" -gt ${toString cfg.baselineMaxAgeSeconds} ]; then
            write_metrics 0 0
            echo "Baseline is ''${baseline_age}s old, past the ${toString cfg.baselineMaxAgeSeconds}s limit; refusing to roll back on stale evidence." >&2
            exit 1
          fi

          if [ -r "${rollbackStamp}" ]; then
            since="$(( now - $(cat "${rollbackStamp}") ))"
            if [ "$since" -lt ${toString cfg.rollback.cooldownSeconds} ]; then
              write_metrics 0 0
              echo "Rolled back ''${since}s ago, inside the ${toString cfg.rollback.cooldownSeconds}s cooldown; refusing to roll back again." >&2
              exit 1
            fi
          fi

          generations="$(${pkgs.nix}/bin/nix-env -p /nix/var/nix/profiles/system --list-generations | wc -l)"
          if [ "$generations" -lt 2 ]; then
            write_metrics 0 0
            echo "No previous generation to return to; refusing to roll back." >&2
            exit 1
          fi

          echo "Rolling back to the previous generation."
          ${pkgs.nix}/bin/nix-env -p /nix/var/nix/profiles/system --rollback
          target="$(readlink -f /nix/var/nix/profiles/system)"

          # The rolled-back profile's own script, not /run/current-system's -
          # that one belongs to the generation being abandoned. `boot` first so
          # the bootloader default reverts even if `switch` then has trouble;
          # no reboot, for the reason in the header.
          boot_ok=1
          /nix/var/nix/profiles/system/bin/switch-to-configuration boot || boot_ok=0
          /nix/var/nix/profiles/system/bin/switch-to-configuration switch || true

          # ------------------------------------------------------------------
          # Judged on what is running, never on what switch-to-configuration
          # returned.
          #
          # Its exit code cannot be used here. It exits non-zero whenever any
          # unit is failing once activation has finished - which is the state
          # this host is in by definition, since that is what verification just
          # found - so a non-zero return says nothing about whether the
          # rollback took. The symlink does.
          #
          # The other direction is what made this check necessary: bootloader
          # installation happens *before* activation, so when it fails,
          # switch-to-configuration exits without activating anything. The
          # profile has already moved by then, and the old code took that as
          # proof of a rollback and reported success while the broken
          # generation kept running.
          # ------------------------------------------------------------------
          running="$(readlink -f /run/current-system)"

          if [ "$running" != "$target" ]; then
            rollback_failed=1
            write_metrics 0 0
            echo "ROLLBACK DID NOT TAKE. The profile was moved to $target, but $running is still running, so activation never happened - most likely switch-to-configuration failed before it got that far. This host is still on the generation that failed verification and needs hands on it now." >&2
            exit 1
          fi

          # A real move happened, so the cooldown applies whatever else went
          # wrong: the point of the stamp is that a re-offered bad revision
          # flaps once a night rather than in a loop.
          echo "$now" > "${rollbackStamp}"

          if [ "$boot_ok" -eq 0 ]; then
            rollback_failed=1
            write_metrics 0 1
            echo "Rolled back, but the bootloader was not updated. Services are on $target now; the next reboot will return to the generation that failed verification. Fix the bootloader before rebooting." >&2
            exit 1
          fi

          write_metrics 0 1
          echo "Rolled back. The host is no longer tracking the promoted ref - fix forward and check it takes the next revision." >&2
          exit 1
        ''
    }
  '';
in
{
  options.cg.upgrade-verify = {
    enable = lib.mkEnableOption "verify a newly activated generation, and revert it if it did not come up";

    criticalUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "caddy.service"
        "nfs-server.service"
      ];
      description = ''
        Units this host cannot be considered well without. Checked with
        `is-active`, so an inactive unit counts as down - a service that never
        started is not a failed one, and is exactly what this looks for.

        Name automount units rather than their mount units where a filesystem
        is mounted on demand: `srv-media.mount` is legitimately inactive most
        of the time, and probing it would revert healthy generations.
      '';
    };

    nfs = {
      server = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          NFS server that `units` cannot start without. While it does not
          answer, those units do not count against the generation, and the
          generation is not recorded as good either.
        '';
      };

      units = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [
          "srv-media.mount"
          "podman-sonarr.service"
        ];
        description = ''
          Units that wait for `server`: mounts, and services that keep retrying
          until the mount is there. Only list a service that cannot get as far
          as its own work without it. One that reaches `failed` still counts.
        '';
      };
    };

    settleSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 120;
      description = ''
        How long to wait after activation before judging anything. A switch
        returns once systemd has accepted the jobs, not once they have settled,
        and a service that crashes on its third restart should still count.
      '';
    };

    restartWatchSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = ''
        How long to watch restart counts for, once things have settled. A unit
        that restarts twice in that time counts as failing, whatever state it
        is in. A loop slower than that is only noticed if it happens to be
        between attempts when looked at.

        The pre-upgrade baseline watches for as long, so this delays the start
        of every upgrade too. Keep it no longer than a waiting container's
        attempt (`media-stack.storage.mountWaitSeconds`), or one that is only
        waiting can restart twice.
      '';
    };

    settleTimeoutSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = ''
        Cap on `systemctl is-system-running --wait`, which otherwise blocks for
        as long as a boot takes to finish - or forever, if one never does.
      '';
    };

    recheckSchedule = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "hourly";
      example = "*:0/30";
      description = ''
        systemd calendar expression for re-checking the running generation,
        alongside the boot and post-upgrade triggers. `null` disables it,
        leaving verification dependent on something thinking to ask for it.

        This is a safety net rather than a schedule: a generation that has
        already been blessed is a no-op, so almost every firing does nothing
        but read a file. What it catches is the case with no trigger at all -
        a `nixos-rebuild switch` run by hand, or an upgrade path that failed
        in a way that skipped its own hook.
      '';
    };

    baselineMaxAgeSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 6 * 60 * 60;
      description = ''
        How old the pre-upgrade snapshot of failing units may be and still be
        used as evidence. Past this, verification reports but will not roll
        back, since it can no longer tell a new failure from an old one.
      '';
    };

    rollback = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Actually revert to the previous generation when verification fails,
          rather than only recording and alerting.

          Off by default on purpose. The failure mode of this module is
          reverting a healthy server, and the way to find that out is to watch
          it decide for a while first.
        '';
      };

      cooldownSeconds = lib.mkOption {
        type = lib.types.ints.positive;
        default = 6 * 60 * 60;
        description = ''
          Minimum interval between automatic rollbacks. A revision that is
          still promoted will be offered again the next night; this bounds that
          to one revert per window rather than a loop.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.system.autoUpgrade.enable;
        message = ''
          cg.upgrade-verify expects system.autoUpgrade.enable. It hangs its
          pre-upgrade baseline off nixos-upgrade.service, and without that
          there is nothing to record what the host looked like before a
          generation was activated.
        '';
      }
    ];

    systemd.tmpfiles.rules = [
      "d ${stateDir} 0755 root root -"
      "d ${metricsDir} 0755 root root -"
    ];

    systemd.services.nixos-upgrade = {
      serviceConfig = {
        ExecStartPre = [ baselineScript ];
        # ExecStopPost fires on both outcomes; ExecStartPost would not fire at
        # all when the upgrade failed. See the header. deploy-metrics.nix hangs
        # off the same hook for the same reason.
        #
        # --no-block: this fires while nixos-upgrade is still deactivating, and
        # the queued job is ordered After=nixos-upgrade.service, so it waits for
        # this unit to finish rather than running mid-activation. Blocking here
        # would deadlock against that ordering, and a verification that waits
        # minutes to settle should not hold the upgrade unit open regardless.
        ExecStopPost = [
          # Ordered before the trigger below, so the record is on disk by the
          # time verification reads it. (It would be anyway - the queued job
          # waits for this unit to deactivate - but not by accident.)
          stagedScript
          "${pkgs.systemd}/bin/systemctl start --no-block nixos-upgrade-verify.service"
        ];
      };
    };

    systemd.services.nixos-upgrade-verify = {
      description = "Verify the running NixOS generation came up healthy";
      # Ordering only, never Conflicts - that would stop nixos-upgrade, which
      # is the unit that just started this one. With After, the job queued by
      # ExecStartPost simply waits for the upgrade to finish, so a rollback can
      # never run while nixos-rebuild is mid-activation.
      after = [ "nixos-upgrade.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = verifyScript;
        # Comfortably more than the waits add up to, so the unit's own timeout
        # never pre-empts the checks it is running.
        TimeoutStartSec = cfg.settleSeconds + cfg.settleTimeoutSeconds + cfg.restartWatchSeconds + 600;
      };
      path = [
        pkgs.coreutils # comm, sort, stat, timeout, tr
        pkgs.gnugrep # machinery-unit exclusion from the new-failure set
        pkgs.gnused
      ];
    };

    # Two triggers in one timer. OnBootSec covers the reboot path, where the
    # generation activates long after nixos-upgrade.service has gone; the
    # calendar entry covers everything with no trigger at all. A timer rather
    # than wantedBy, so verification is not inside the boot transaction it
    # waits on.
    #
    # Deliberately not Persistent: a missed calendar run would then fire at
    # boot, which is what OnBootSec is already there for.
    systemd.timers.nixos-upgrade-verify = {
      description = "Timer for post-boot and periodic generation verification";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        Unit = "nixos-upgrade-verify.service";
      }
      // lib.optionalAttrs (cfg.recheckSchedule != null) {
        OnCalendar = cfg.recheckSchedule;
      };
    };
  };
}
