---
title: Troubleshooting the link
description: The failures you will actually hit, what each one means, and the shortest fix.
---

Start with the link card's `last_error`. It names the stage that failed, which is usually enough to pick the row below.

## No device

**The card stays on `waiting_for_device`.**

- USB debugging is off. Turn it on and replug.
- The cable is charge-only. Swap it for the cable that came with the tablet.
- The RSA prompt was dismissed. On the tablet, *Developer options → Revoke USB debugging authorisations*, then replug.
- A stale adb server is holding an old device list. Run `adb kill-server` then `adb devices`.

## Device is unauthorized

`adb devices` lists the tablet as `unauthorized`. The host's key has not been accepted. Unlock the tablet, replug, and accept the prompt with *Always allow* ticked. If no prompt appears, revoke authorisations as above.

## Forwards fail to install

Usually a port collision or a permission problem with the adb server. Check:

```powershell
adb forward --list
adb forward --remove-all
```

Restart the client afterwards. The bridge selects fresh ports on start, so a collision with a previous instance resolves itself.

## MTP stopped working

A forward survived a crash and the app never removed it. One command fixes it:

```powershell
adb forward --remove-all
```

ChoshiDesk removes its forwards on a clean exit; only a kill leaves them behind.

## Link is forwarded but there is no picture

- The virtual display driver is not installed. Install it and reboot.
- The driver is installed but disabled in Device Manager. Enable it.
- The tablet app is not running, or is on a different port. Restart both sides.

## Speed reads `high` when the port is USB 3

- The cable is USB 2. Try a data-rated 3.x cable.
- The tablet is behind a USB 2 hub. Plug it into the machine directly.
- A dock renegotiated the link when a monitor was attached. Replug the tablet.

## Pen draws but has no pressure

The tablet is reporting a touch contact rather than a stylus sample. Check the tablet's stylus settings and make sure the pen is paired with the panel, not with a Bluetooth accessory mode that bypasses the digitiser.

## `reconnect_count` keeps climbing

The cable or the port is loose. Try another port, then another cable. A link that reconnects every few seconds will also reset the encoder, so the picture will look like it is degrading.

## Logs

The client writes a local log. The useful lines are the adb invocation, the detected serial, the negotiated speed and the two forward ports. Nothing in the log contains window contents or pen samples.
