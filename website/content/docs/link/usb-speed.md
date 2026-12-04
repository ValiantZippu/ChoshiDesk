---
title: Link speed
description: How ChoshiDesk reads the real negotiated USB speed instead of guessing from a port number.
---

A cable can look identical to another cable and negotiate half the bandwidth. ChoshiDesk does not guess: it asks Windows what the port actually negotiated.

## The IOCTL

The inspector walks the USB hub tree, finds the node the tablet is attached to, and issues:

```
IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2
```

The V2 structure reports the connection speed directly. The call is made with a raw 16-byte payload rather than a typed wrapper, because the structure layout differs between Windows versions.

## The reported values

| Value | Meaning | Practical ceiling |
| --- | --- | --- |
| `low` | USB 1.1 low speed | Not usable for video |
| `full` | USB 1.1 full speed | Not usable for video |
| `high` | USB 2.0 high speed | ~22 Mbps |
| `super_speed` | USB 3.0 / 3.1 Gen 1 | ~40–55 Mbps |
| `super_speed_plus` | USB 3.1 Gen 2 | 55 Mbps and up |
| `unknown` | The IOCTL failed or the device is behind an unusual hub | Treat as USB 2 |

`unknown` is not an error state; it means the ceiling cannot be proven, so the encoder falls back to the conservative budget.

## Why it matters

The encoder needs a ceiling before it can choose a bitrate. Without one it discovers the limit by dropping frames, which looks like a broken app rather than a slow cable. With the measured value it can pick a resolution and frame rate that fit, and say so on the link card.

## Hubs and docks

A hub adds a node between the host and the tablet. The speed reported is the speed of the *last* link — the hub-to-tablet hop, not the host-to-hub hop. A USB 3 tablet behind a USB 2 hub reports `high`, which is correct: that is the path the packets take.

Docks that multiplex display output can also change the negotiated speed when a monitor is plugged in. If the link drops from SuperSpeed to high after docking, the dock is the cause.

## Checking it yourself

Windows does not expose this in Device Manager in a readable way. The client's link card is the easiest place to see the value; `usb_inspector::inspect_json()` returns the same data for scripting:

```json
{
  "supported": true,
  "devices": [
    {
      "serial": "R58M1234ABC",
      "product": "SM-X710",
      "speed": "super_speed",
      "vendor_id": "04E8",
      "product_id": "6860"
    }
  ],
  "android": { "serial": "R58M1234ABC", "speed": "super_speed" },
  "note": null
}
```
