---
title: Pen and touch
description: How stylus samples become a Windows pen with 4096 pressure levels, tilt, barrel and eraser.
---

Windows distinguishes a pen from a mouse, and applications rely on that distinction: a drawing app enables pressure curves only for pen input, a note app enables palm rejection only for pen input, and the Ink workspace appears only when a pen exists.

ChoshiDesk creates real synthetic pointer devices so the distinction survives.

## Synthetic devices

At startup the client calls `CreateSyntheticPointerDevice` twice:

| Device | Type | Purpose |
| --- | --- | --- |
| Pen | `PT_PEN` | Stylus with pressure, tilt, barrel and eraser |
| Touch | `PT_TOUCH` | Up to ten simultaneous contacts |

Each device is registered for the whole desktop, not for a window. The injected input therefore lands wherever the pointer is, exactly like a physical digitiser.

## Pen fields

| Field | Range | Source |
| --- | --- | --- |
| X, Y | Virtual-monitor pixels | Tablet digitiser |
| Pressure | 0–4096 | Tablet pressure axis |
| Tilt X, Y | −90° to 90° | Tablet tilt axes |
| Barrel | Pressed / released | Stylus side button |
| Eraser | True / false | Stylus tail |

If the tablet reports only 1024 pressure levels, the value is scaled to the 4096 range rather than clamped, so light strokes stay light.

## Touch

`PT_TOUCH` carries up to ten contacts, each with its own pressure and contact rectangle. That is what makes pinch-to-zoom, two-finger scroll and palm rejection behave like a real touchscreen instead of a single finger dragging a mouse.

## Timing

Each input packet carries the tablet's sample timestamp. The client releases samples in order and keeps the timestamp with the injection, so a stroke that arrives in a burst is replayed at its original cadence instead of appearing as a staircase.

## Hover

A pen reports hover before it touches. The synthetic device does the same: moving the stylus above the glass updates the cursor without a button press, which is what drawing apps use for brush previews.

## What is not synthesised

- **Barrel rotation.** Most tablet pens do not report it; when they do, it is not yet forwarded.
- **Hover distance.** Windows has no field for it; only the in-range state is reported.
- **Bluetooth pen buttons.** Buttons handled by the pen's own firmware never reach the digitiser, so they cannot be forwarded. The barrel button on the digitiser works.
