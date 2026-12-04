---
title: The first link
description: A walkthrough from a cold tablet to a forwarded link, with the state names the client reports.
---

This page walks through the first connection and names every state you will see on the way.

## Before you start

- The Windows client is installed.
- USB debugging is enabled on the tablet.
- The tablet is unlocked.
- You are using a data-capable cable.

## Step by step

1. **Plug the tablet into the PC.** Use a port directly on the machine if you can; a hub adds a node between the PC and the tablet and complicates speed reporting.
2. **Accept the RSA prompt on the tablet.** Tick *Always allow from this computer* so the next link does not ask again.
3. **Confirm the host sees it.**

   ```powershell
   adb devices
   ```

   The tablet must be listed as `device`. `unauthorized` means the prompt was dismissed; `offline` usually means a stale adb server.

4. **Open ChoshiDesk.** The link card starts in `waiting_for_device` and moves to `forwarded` once both ports are installed.
5. **Note the two ports.** The card shows the bulk port (video and audio) and the express port (input). They are chosen at start time, not fixed constants.
6. **Check the reported speed.** *SuperSpeed* or *SuperSpeed+* means a USB 3 link; *high speed* means USB 2 and a lower bitrate ceiling.

## The states on the card

| State | Meaning |
| --- | --- |
| `stopped` | The bridge is not running |
| `waiting_for_device` | adb is up, no authorised tablet attached yet |
| `forwarded` | Both forwards are installed; the link is ready |
| `error` | The last attempt failed; `last_error` holds the reason |

The card also reports `reconnect_count`, which increments every time the watcher re-installs forwards after a re-plug. A count that keeps climbing usually means a loose cable.

## What happens under the hood

On start, the bridge installs its forwards and launches a watcher that polls every 500 ms. On a tablet appearing, it installs or repairs both forwards. On exit, it removes every forward it created, so ADB and MTP behave exactly as they did before the app ran.

If the app is killed rather than closed, a forward can survive. `adb forward --remove-all` clears it.

## Next

- [The transport](/docs/link/transport/) — what the adb link actually is.
- [Two lanes](/docs/link/lanes/) — why input does not share a socket with video.
