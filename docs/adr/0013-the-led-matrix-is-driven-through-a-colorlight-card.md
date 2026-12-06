# ADR 0013: The LED matrix is driven through a ColorLight card

- **Status:** Accepted
- **Date:** 2026-12-06
- **Related Artefacts:**
    - Supersedes: ADR 0010 (the LED matrix maps its registers through relaxed /dev/mem)
    - Amends: ADR 0011 (only a frame sink holds the LED matrix)
    - Design: corygyarmathy/matrix-display#18, the sink in corygyarmathy/matrix-display#19
    - Implemented in: `modules/services/led-matrix.nix`

## Context

rpi01 drove its four 64×64 panels from the GPIO header through an Adafruit Bonnet and hzeller/rpi-rgb-led-matrix. That library maps the SoC's registers through `/dev/mem`, which needed `iomem=relaxed` (ADR 0010), starts as root, holds a real-time thread on an isolated core, and keeps the mappings for the life of the process. Even then the panels flickered unless the GPIO was slowed and the Pi kept off undervoltage. A ColorLight 5A-75B receiver card refreshes HUB75 panels on its own clock and takes frames as raw Ethernet packets, in a reverse-engineered format that FPP's driver already sends.

## Decision

The panels hang off a ColorLight 5A-75B, plugged straight into rpi01's Ethernet port, which carries nothing else: no address, no DHCP, no IPv6, and NetworkManager does not manage it. The frame sink sends to the card over an `AF_PACKET` socket. It runs as an unprivileged user with only `CAP_NET_RAW`, ambient, and drops that once the socket is open. The card's configuration is set once from LEDVision on a PC and saved to the card; rpi01 never writes it.

ADR 0011's split stands: the sink is still the only process that drives the panels, and the renderer still reaches it only through the socket. What the sink holds is now a packet socket on one port, not register mappings.

## Consequences

**Positive**

- `/dev/mem` goes back to the fleet's strict default, and the service no longer starts as root or needs `CAP_SYS_RAWIO`, `CAP_SYS_NICE`, an isolated core or relaxed kernel tunables.
- The card refreshes the panels itself, so a busy or throttled Pi no longer shows as flicker.
- The sink is plain C++ against libc. The vendored matrix library and its updater go.

**Negative**

- The wire format is undocumented and could change with the card's firmware. The card is pinned only by not updating it.
- The card's settings live on the card, outside this repository. A replaced card has to be set up again from LEDVision.
- The sink shares the host's network namespace, to reach the port. `RestrictAddressFamilies` and `IPAddressDeny` keep it off IP, but a compromised sink could send any frame on that one port.
- The card takes 8 bits a channel, so dark gradients rely on the sink dithering at about 100 frames a second without the panels' vsync to pace it.

## Alternatives considered

- **Stay on the Bonnet.** Keeps ADR 0010's relaxed `/dev/mem` and the root start, and the flicker the GPIO timing gave.
- **Use the 5A-75B's FPGA with open firmware (e.g. a LiteX or Yosys design).** Full control of timing and bit depth, but a firmware project of its own, and the stock card already does the job.
