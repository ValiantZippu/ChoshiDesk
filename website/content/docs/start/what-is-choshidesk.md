---
title: What ChoshiDesk is
description: A wired second screen for Windows, built on a tablet you already own.
---

ChoshiDesk turns an Android tablet into a second display for a Windows PC. The tablet is not mirrored, not streamed through a browser tab, and not reached over the network: it is a monitor with its own resolution, refresh rate and DPI, connected by one USB-C cable.

Two things make it more than a spare screen:

1. **It is a real monitor.** Windows enumerates it, lets you drag windows onto it, and reports its DPI so text is the right size.
2. **It is a real pen surface.** The tablet's stylus arrives in Windows as a pen with pressure, tilt, barrel and eraser — not as a mouse.

## The pieces

| Piece | What it does |
| --- | --- |
| Windows client | Owns the virtual monitor, the encoder, the pen injection and the link |
| Android app | Decodes the stream, draws it, and reports touch and stylus samples |
| `choshi-core` | Link inspection, the adb transport, the dual-lane sockets and the stylus injection |
| Virtual display driver | An IddCx driver that makes Windows believe a panel is attached |

## The link in one sentence

ChoshiDesk uses the Android Debug Bridge that already ships with Android: the host opens two forwarded TCP ports, one for pixels and audio, one for input, and keeps them alive with a device watcher.

There is no rendezvous server, no account and no relay. With the cable plugged in, the link works with every network interface turned off.

## What it deliberately does not do

- It does not reach a remote machine over the internet. The upstream client does that; this fork is for the desk.
- It does not mirror the primary display. The tablet is a second monitor.
- It does not require root, a custom ROM, or a vendor daemon on the tablet.

## Current state

Phases 1 to 4 are in the tree: USB link inspection, the adb transport with its two forwards, the 20-byte input lane with its 50 ms telemetry ACK, the hardware-ID display lock, synthetic pen and touch injection, hub keyboard and mouse passthrough, the hardware-decoded Android surface with its GLES sharpening shader, and the four-palette suite interface. Phase 2 still lacks the virtual audio endpoint, and Phase 5 covers packaging and first-run work. See the [roadmap](/roadmap/) for what is shipped and what is next.
