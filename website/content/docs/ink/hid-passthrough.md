---
title: HID passthrough
description: When an application insists on a raw HID device, samples are forwarded with SendInput instead of the synthetic pointer path.
---

Most Windows applications consume pen and touch through the pointer stack, which the synthetic devices feed directly. A few do not: they open the digitiser as a raw HID device and read its reports themselves. For those, a synthetic pointer is invisible.

ChoshiDesk keeps a second path for exactly that case.

## How it differs

| Path | Mechanism | Seen by |
| --- | --- | --- |
| Synthetic pointer | `CreateSyntheticPointerDevice` + `InjectSyntheticPointerInput` | Pointer stack, Windows Ink, most apps |
| HID passthrough | `SendInput` with a raw input report | Apps that open HID directly |

The passthrough path does not create a device; it replays the tablet's original report shape through `SendInput`, so the receiving application sees the same byte layout a physical digitiser would produce.

## When it is used

- A drawing application reads the pen as a HID device and ignores pointer messages.
- A legacy application uses raw input and expects report IDs.
- A test harness needs to verify the exact report the tablet produced.

For ordinary desktop use, the synthetic pointer path is better: it composes with Windows Ink, carries tilt and pressure into the pointer stack, and does not depend on a specific report descriptor.

## Report fidelity

The passthrough forwards the report as received. It does not re-scale pressure, reorder fields or drop the report ID. If the tablet's descriptor says 1024 pressure levels, the application sees 1024 levels.

That fidelity is the point, and also the limit: an application with a hard-coded descriptor for a different digitiser may still reject the report. ChoshiDesk cannot fix a descriptor mismatch without pretending to be that specific device.

## Choosing the path

The client prefers the synthetic pointer path. HID passthrough is enabled per application when a user reports that a specific tool does not see the pen. It is not a global switch, because global passthrough would lose Windows Ink integration for everything else.

## Safety

The passthrough only injects during an active link and only for samples that arrived from the paired tablet. It does not synthesise reports on its own, and it stops the moment the link drops.
