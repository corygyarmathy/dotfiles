# Alerting

Alerts about the alerting pipeline itself. The lanes are described in [fleet-map.md](fleet-map.md#where-notifications-go).

## AlertPushFailing

**Severity:** warning · **Lane:** email only (push is the thing that is broken)
**Fires when:** a host's Alertmanager has failed to deliver at least two batches of alerts to its ntfy bridge within 25 minutes. It retries each batch for up to 10 minutes first, so ntfy restarting in the 04:00 upgrade window does not fire it. It needs alerts to deliver: push breaking while nothing is firing goes unnoticed here. It also cannot see a push that ntfy accepted but the phone never received.

While this is firing, every alert is reaching you by email only. Check your inbox for what push would have told you.

### Do now

- On the host named by the alert: `journalctl -u alertmanager-ntfy -n 50`. `502 Bad Gateway` means the bridge reached Caddy but ntfy behind it is down; `connection refused` means the bridge itself is down.
- On homelab01: `systemctl status ntfy-sh`. A failed server here fails push for both hosts.
- `curl -sI https://ntfy.gyarmathy.co` from anywhere: if this fails too, see [tunnel-and-probes.md](tunnel-and-probes.md).

### Fix

- ntfy-sh failed after an upgrade: read its journal and fix the cause; the 2026-09-25 case was a missing `ntfy-sh` user after a nixpkgs bump (#316).
- Bridge failing on auth (`401`/`403`): the token in `monitoring/ntfy/alerts-token` no longer matches a user in ntfy's `user.db`; re-create it as in the header of `modules/services/ntfy.nix`.
- Resolves on its own within about 25 minutes of push working again.

## Watchdog

**Severity:** pages through Pushover, from healthchecks.io's `watchdog` check
**Fires when:** no heartbeat has arrived from either host's Alertmanager for about 20 minutes. The alert itself fires permanently, by design; the page means it _stopped_ arriving.

No alert of any kind can be trusted to reach you while this is down.

### Do now

- Is the house offline? Try `https://alive-homelab01.gyarmathy.co` from mobile data. No answer means power, the uplink, or homelab01.
- On either host: `systemctl status alertmanager prometheus`, then `journalctl -u alertmanager -n 50`. Errors for receiver `heartbeat` mean Alertmanager runs but cannot reach healthchecks.io.

### Fix

- Both hosts down: power and router first, then [node.md](node.md).
- Everything healthy and still paging: check that `monitoring/heartbeat/watchdog-url` matches the check's ping URL, and [status.healthchecks.io](https://status.healthchecks.io).

## Push canary

**Severity:** pages through Pushover, from healthchecks.io's `push-canary` check
**Fires when:** homelab01 has not completed a push round trip through ntfy's public address for about 20 minutes. Nothing is expected between 04:00 and 05:00, the reboot window.

Push is down, so anything firing is in your email only. **Read the alerts folder first**: this page may be the only sign of a critical.

### Do now

- `watchdog` paging too means the whole house is unreachable; start there.
- On homelab01: `journalctl -u push-canary -n 20`. `401`/`403` is the token, `502` or `530` is ntfy or the tunnel, and "heartbeat ping failed" means push itself is fine.
- `systemctl status ntfy-sh cloudflared-tunnel`. For the tunnel, see [tunnel-and-probes.md](tunnel-and-probes.md).

### Fix

- As for [AlertPushFailing](#alertpushfailing). To test a fix without waiting: `systemctl start push-canary`, then read its journal.
- It does not cover the phone itself. Canary green but no notifications: check the ntfy app's subscription and battery settings.
