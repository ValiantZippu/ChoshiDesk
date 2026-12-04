---
title: The virtual display
description: How the IddCx driver makes the tablet a monitor Windows can drag windows onto.
---

A stream is not a monitor. Until Windows believes a panel is attached, there is no coordinate space to place windows in, no DPI to report, and nothing for the shell to extend onto.

ChoshiDesk solves that with an **Indirect Display Driver** built on IddCx.

## What the driver does

- Enumerates one virtual monitor, `CHOSHI_VDD_01`.
- Publishes an EDID so the monitor has a name, a size and a set of modes.
- Reports the tablet's resolution and refresh as the active mode.
- Hands each composed frame to the client, which encodes and sends it.
- Reports per-monitor DPI so the shell scales windows correctly.

The display exists whether or not the tablet is streaming. That is deliberate: a monitor that vanishes when the cable wiggles rearranges every window on it.

## Why IddCx

IddCx is the supported way to add a display without writing a kernel-mode WDDM driver from scratch. It runs in user mode, is signed as a normal driver package, and survives Windows updates better than hooking the display stack.

The alternative — a mirror driver or a virtual desktop hack — either loses the separate coordinate space or breaks composition. Neither is acceptable for a product whose only job is being a second monitor.

## Modes

| Mode | Refresh | Notes |
| --- | --- | --- |
| 2560 × 1600 | 60 Hz | Default for 16:10 tablets |
| 2560 × 1600 | 120 Hz | When panel and cable allow |
| 1920 × 1200 | 60 Hz | Fallback for USB 2 links |
| 1280 × 800 | 60 Hz | Emergency fallback |

The mode list is exposed through the EDID, so Windows' display settings show a normal dropdown rather than a custom page.

## DPI

The driver reports a per-monitor DPI derived from the tablet's physical size and its resolution. A 12.4-inch 2560 × 1600 panel lands near 240 DPI, so a window that is 400 px wide on the laptop stays the same physical size on the tablet instead of shrinking.

Applications that are not per-monitor DPI aware are scaled by the shell; the result is blurry in the same way it is on any mixed-DPI desk, but it is consistent.

## What the driver is not

- It is not a mirror. The tablet is a second monitor with its own desktop area.
- It is not a remote session. No network is involved.
- It is not a replacement for the GPU driver. It composes what the desktop already renders.

## Installing it

The driver ships as a signed package beside the client. Installation needs elevation once. After a reboot, the display appears in *Settings → Display* even before the tablet is connected.
