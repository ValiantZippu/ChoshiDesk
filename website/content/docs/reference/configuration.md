---
title: Configuration
description: The settings the client exposes, where they live, and what the FFI surface returns.
---

## Where settings live

| Mode | Location |
| --- | --- |
| Portable | Beside `choshi.exe` |
| Installed | `%APPDATA%\ChoshiDesk` |

Nothing is written to the registry, and nothing is synced.

## Link settings

| Key | Default | Meaning |
| --- | --- | --- |
| `link.auto_start` | `true` | Start the bridge when an authorised tablet is attached |
| `link.watch_interval_ms` | `500` | Device watcher period |
| `link.remove_forwards_on_exit` | `true` | Clean up forwards on exit |
| `link.prefer_usb3` | `true` | Refuse to fall back to a slower port without warning |

## Video settings

| Key | Default | Meaning |
| --- | --- | --- |
| `video.codec` | `auto` | `auto`, `h264`, `h265` or `av1` where supported |
| `video.max_mbps` | measured ceiling | Hard cap; never exceeds the measured link |
| `video.fps` | `60` | Target frame rate |
| `video.mode` | `2560x1600` | Preferred mode, subject to the EDID list |

## Pen settings

| Key | Default | Meaning |
| --- | --- | --- |
| `ink.mode` | `synthetic` | `synthetic` or `hid` |
| `ink.pressure_levels` | `4096` | Output range; input is scaled |
| `ink.touch_points` | `10` | Maximum simultaneous contacts |
| `ink.palm_rejection` | `true` | Ignore large contacts while a pen is in range |

## Audio

| Key | Default | Meaning |
| --- | --- | --- |
| `audio.enabled` | `true` | Render the tablet as an output endpoint |
| `audio.codec` | `opus` | Stereo, 48 kHz |
| `audio.microphone` | `false` | Reverse path; off by design |

## FFI surface

The Flutter layer calls six JSON-returning functions. Each returns a string that the client parses once per update:

| Function | Returns |
| --- | --- |
| `choshi_usb_inspect` | Device list and negotiated speeds |
| `choshi_link_start` | Bridge state after start |
| `choshi_link_stop` | Bridge state after stop |
| `choshi_link_status` | Current bridge state |
| `choshi_input_state` | Pen and touch readiness |
| `choshi_link_restart` | Bridge state after a full restart |

The bridge object has this shape:

```json
{
  "state": "forwarded",
  "serial": "R58M1234ABC",
  "adb_path": "C:\\platform-tools\\adb.exe",
  "video_port": 47821,
  "input_port": 47822,
  "forwards": ["tcp:47821", "tcp:47822"],
  "reconnect_count": 0,
  "last_error": null
}
```

On a platform without Windows, the functions return `ChoshiError::Unsupported` rather than failing to compile, so the Flutter shell builds everywhere.
