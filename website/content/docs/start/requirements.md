---
title: Requirements
description: The Windows build, the Android build, the cable, and the one setting you must change on the tablet.
---

## Windows

- Windows 10 1809 or newer, x86_64.
- A free USB-A or USB-C port. USB 3 ports give a much higher bitrate ceiling than USB 2.
- Permission to install a driver once. The display driver needs elevation; the client itself does not.
- `adb` on `PATH`, or `adb.exe` beside the client.

Windows 11 is the primary development target. Windows 10 works but receives less testing.

## Android

- Android 9 or newer.
- arm64-v8a or armeabi-v7a. There is no x86 build; emulators are not a target.
- USB debugging enabled, and the host authorised once.
- A stylus if you want pen input. Touch works without one.

The tablet does not need root. It does not need a custom ROM. It does not need any app installed beyond ChoshiDesk itself.

## The cable

This is the part people underestimate.

| Cable | Result |
| --- | --- |
| USB-C to USB-C, 3.1 Gen 2, data-rated | Best: SuperSpeed+, 55 Mbps and up |
| USB-C to USB-A, 3.0, data-rated | Good: SuperSpeed, 40–55 Mbps |
| Any USB 2.0 data cable | Usable: high speed, ~22 Mbps |
| Charge-only cable | No link at all |

A cable that charges a phone is not necessarily a cable that carries data. If the link card never leaves *waiting for device*, try the cable that came with the tablet before changing any setting.

## Not required

- An internet connection
- A ChoshiDesk account, or any account
- Google Play Services
- Wi-Fi
- A specific tablet brand
