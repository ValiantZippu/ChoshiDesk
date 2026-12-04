---
title: Install ChoshiDesk
description: From one USB-C cable to a working second screen — the Windows client, USB debugging on the tablet, and the first link.
---

Two installs, one cable. The Windows side owns the virtual monitor and the pen; the tablet side draws the stream and reports the stylus. You only do the setup once.

<div class="prose-note" markdown="1">

ChoshiDesk is in development. The wired link, the adb transport and Windows Ink injection work today; the virtual display driver lands with Phase 2 of the [roadmap](/roadmap/). The steps below describe the complete install.

</div>

## 1. Install the Windows client

1. Download the Windows archive from [Download](/download/).
2. Unzip it somewhere permanent — `C:\Program Files\ChoshiDesk` or a portable folder.
3. Run `choshi.exe` once so Windows registers the executable.
4. Install the virtual display driver from `choshi-vdd.zip`. This is the only step that asks for elevation.
5. Reboot if Windows asks you to. The display will not appear until the driver is loaded.

The client keeps its settings beside the executable in portable mode, or under `%APPDATA%\ChoshiDesk` when installed. Nothing is written outside those two places.

## 2. Enable USB debugging on the tablet

The link uses the stock Android Debug Bridge, so the tablet must allow it:

1. Open **Settings → About tablet**.
2. Tap **Build number** seven times to unlock developer options.
3. Open **Settings → System → Developer options**.
4. Turn on **USB debugging**.
5. Connect the tablet and accept the **Allow USB debugging?** prompt. Tick *Always allow from this computer*.

If the prompt never appears, unplug and replug the cable, then run `adb devices` from a terminal. A device listed as `unauthorized` is waiting for that prompt.

## 3. Check that the host sees the tablet

```powershell
adb devices
adb shell getprop ro.product.model
```

The first command should list one device as `device` (not `offline` or `unauthorized`). The second prints the model name — useful when you report a bug.

If `adb` is not installed, install Android Platform Tools and add its folder to `PATH`. ChoshiDesk looks for `adb` on `PATH` first and then beside its own executable.

## 4. Plug in and link

1. Connect the tablet with a data-capable USB-C cable. Charge-only cables are the most common cause of a link that never appears.
2. Open ChoshiDesk. The link card should move from **waiting for device** to **forwarded**.
3. The card reports the negotiated USB speed, the two forward ports and the pen state.
4. Accept the display prompt on the tablet once the virtual monitor is installed.

On the first run ChoshiDesk installs two forwards and removes them on exit. That is deliberate: `adb forward --remove-all` leaves ADB and MTP exactly as they were before the app started.

## Which cable should I use?

| Cable | Negotiated link | Practical ceiling |
| --- | --- | --- |
| USB-C to USB-C, 3.1 Gen 2 | SuperSpeed+ | 55 Mbps and up |
| USB-C to USB-A, 3.0 | SuperSpeed | 40–55 Mbps |
| Any USB 2.0 cable | High speed | ~22 Mbps |
| Charge-only cable | None | Link never appears |

ChoshiDesk reads the real negotiated speed from the hub, so the badge on the link card tells you which row you are in. Use the short, thick cable that came with the tablet before buying anything.

## Common problems

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Link stays on *waiting for device* | Debugging off, or a charge-only cable | Enable USB debugging, swap the cable |
| Device shows as `unauthorized` | The RSA prompt was dismissed | Revoke USB debugging authorisations and replug |
| Link works, no second monitor | Driver not installed or not loaded | Install `choshi-vdd.zip`, reboot |
| Pen draws but has no pressure | Tablet reports no pressure axis | Check the tablet's stylus settings |
| MTP stops working after exit | A stale forward survived a crash | Run `adb forward --remove-all` once |

More detail lives in [Troubleshooting the link](/docs/link/troubleshooting/).
