---
title: EDID and modes
description: What the virtual monitor advertises, why 16:10 is the default, and how the mode list is chosen.
---

Windows learns almost everything about a monitor from its **EDID** — a small binary block describing the maker, the physical size, the supported timings and the preferred mode. The virtual display publishes one so it behaves like hardware.

## Why a persistent EDID

Without an EDID, a virtual monitor is anonymous. The shell cannot name it, the resolution list is generic, and some applications refuse to run on it. A persistent EDID also means the monitor keeps its identity across reboots: window positions are restored, and the display does not appear as a new device every session.

## What is advertised

| Field | Value |
| --- | --- |
| Manufacturer | `CSH` |
| Product name | `CHOSHI_VDD_01` |
| Physical size | 16:10, tablet-class |
| Preferred timing | 2560 × 1600 @ 60 Hz |
| Additional timings | 2560 × 1600 @ 120 Hz, 1920 × 1200 @ 60 Hz, 1280 × 800 @ 60 Hz |

The 120 Hz timing is advertised only when the panel reports support, so a 60 Hz tablet is not offered a mode it cannot show.

## Choosing a mode

The client picks the highest mode that fits the measured link ceiling:

- **SuperSpeed+** — 2560 × 1600 at 120 Hz where the panel allows, otherwise 60 Hz.
- **SuperSpeed** — 2560 × 1600 at 60 Hz.
- **High speed (USB 2)** — 1920 × 1200 at 60 Hz, dropping further if the encoder cannot hold the bitrate.
- **Unknown** — treated as USB 2 until proven otherwise.

The choice is visible on the link card, so a low-resolution session is explainable.

## Rotation

Landscape is the default. Windows' display settings can rotate the virtual monitor, and the client follows the rotation when it encodes, so a portrait tablet does not letterbox a landscape desktop.

## Colour

The EDID advertises sRGB. The encoder preserves the desktop's colour space; there is no tone mapping on the path, because a second monitor should show what the first one shows.

## Changing the mode

Use Windows' own display settings. The driver does not add a control panel; the tablet is a monitor, and monitors are configured by the OS. The only ChoshiDesk-specific control is the bitrate cap, which follows the measured link rather than the selected mode.
