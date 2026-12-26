# ADR 0016: The tunnel goes through Caddy

- **Status:** Proposed
- **Date:** 2026-12-25
- **Related Artefacts:**
    - Answers: #427
    - Implemented by: `modules/services/cloudflare-tunnel.nix`, `modules/services/reverse-proxy.nix`
    - Checked by: `checks/reverse-proxy.nix`, `checks/publish.nix`

## Context

A public service had two front doors. LAN clients reached it through Caddy. The internet reached it through cloudflared, which dialled the service directly. Caddy's rate limits and security headers were written for the internet and only ever applied to the LAN, and nothing failed to say so.

The gap was in use. In the week before this decision about 10,100 of the tunnel's 26,500 responses were 404s, which is what scanning looks like, and Home Assistant was public with neither a rate limit nor its own login bans.

## Decision

cloudflared hands every public hostname to Caddy on the same host, and Caddy is the only thing that knows where a service runs.

Caddy takes the visitor's address from `Cf-Connecting-IP`, and believes it only on connections from loopback. Every rule about who a client is uses that address: rate limits, the LAN-only allowlist, and what the service is told. The allowlist has to, because by connection address the whole internet now arrives as `127.0.0.1`.

Loopback itself is not local. A request that comes through the tunnel without the header is treated as a stranger's, so a change at Cloudflare that drops the header fails closed.

Rate limits apply to visitors from the internet and not to the LAN, where services call each other through the same proxy.

## Consequences

**Positive**

- One place decides what a public request may do, and the LAN and the internet get the same answer.
- Each service sees the visitor's address, in the same header, on both paths.
- Login endpoints have a limit of their own, far below the one for ordinary traffic. Miniflux's API and Wallabag's token route also take a password in ways that limit cannot count, and those are refused from the internet.

**Negative**

- Caddy on homelab01 is now a single point of failure for the internet as well as the LAN. Push alerts already published through it, and email does not depend on it.
- cloudflared's error metric now means that Caddy is unreachable. A failed service is a 502 from Caddy, and `ServiceDown` is what reports it.
- Any process on homelab01 that can reach loopback can claim to be any visitor.
- Grimmory's OPDS and Komga feeds take a password on every request, and e-readers need them away from home. Guessing there meets only the ordinary limit.
- An IPv6 visitor is counted by its /56. One who holds a larger block has a budget for each /56 in it, which is 256 for a /48. Where a provider gives homes a /64 each, up to 256 of them share a budget.
- The limiter's memory grows with the number of visitors. A flood from many networks can push Caddy past its memory cap, which restarts it. It is always restarted, so a flood interrupts the services but does not leave them down.

## Alternatives considered

- **Rate-limit rules at Cloudflare.** Stops the traffic before it uses the house's connection. Rejected as the only control because the rules would live in a dashboard, outside this repository and its checks, and would do nothing for the headers. It can still be added in front.
- **Rely on each service's own login protection.** Rejected because it varies by service, and Home Assistant's is off for a reason that still holds.
- **A second Caddy listener for the tunnel only.** Keeps the LAN-only vhosts off the tunnel's path altogether. Rejected because every public vhost would be declared twice, and judging clients by their real address already refuses a visitor on a LAN-only vhost.
