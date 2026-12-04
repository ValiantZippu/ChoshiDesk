---
title: The transport
description: Why ChoshiDesk uses adb instead of a custom daemon, and what the host actually opens.
---

ChoshiDesk uses the **Android Debug Bridge** as its transport. Not a vendored copy, not a replacement protocol — the same `adb` server that Android platform tools install.

## Why adb

- **It is already there.** Every Android device exposes it once USB debugging is on. Nothing needs to be sideloaded first.
- **It survives re-plugs.** The adb server tracks devices and reconnects without the app inventing its own device enumeration.
- **It does not need root.** Forwarded TCP ports are a standard, documented feature.
- **It is honest about failure.** `adb devices` tells you `unauthorized`, `offline` or `device`, which is more than most bespoke transports do.

The trade-off is that adb must be installed on the host. ChoshiDesk treats that as acceptable: anyone debugging an Android device already has it.

## What the host opens

The bridge starts an adb server if one is not already running, waits for an authorised device, then installs two forwards:

```powershell
adb forward tcp:<videoPort> tcp:<videoPort>
adb forward tcp:<inputPort> tcp:<inputPort>
```

Both ports are chosen at runtime and reported by the bridge, so two instances on one machine do not collide.

The tablet side listens on the matching ports inside its own app process. Frames and audio arrive on the first; pointer, touch and stylus samples arrive on the second.

## Lifecycle

| Event | What the bridge does |
| --- | --- |
| Start | Launches adb if needed, selects ports, begins watching |
| Device attaches | Installs both forwards, records the serial |
| Device detaches | Marks the link as waiting, keeps the ports reserved |
| Re-plug | Repairs stale forwards, increments `reconnect_count` |
| Exit | Removes every forward it installed |

Forwards are removed rather than left behind because MTP and other adb users share the same server. A client that leaves forwards around slowly breaks the machine it runs on.

## What the bridge exposes

The Rust side returns JSON so the Flutter layer never parses adb output itself:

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

`state` is one of `stopped`, `waiting_for_device`, `forwarded` or `error`. The card in the client is a direct rendering of this object.

## Security

adb forwards are local to the host. Nothing is exposed to the network. The tablet must still authorise the host's RSA key the first time, and that authorisation is the only trust decision in the link.
