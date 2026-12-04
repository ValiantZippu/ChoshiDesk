---
title: Glossary
description: The words this documentation uses precisely, and what they mean here.
---

**adb** — Android Debug Bridge. The stock tool that talks to an Android device over USB. ChoshiDesk uses its port forwarding as the link transport.

**Bulk lane** — The TCP connection carrying encoded video and audio. Buffered and adaptive.

**Chiru** — The typeface used by the site and the client, covering Latin, kana and kanji in one family.

**EDID** — The binary block a monitor uses to describe itself to Windows: identity, physical size, timings. The virtual display publishes a persistent one.

**Express lane** — The TCP connection carrying input packets, with `TCP_NODELAY` set. Never shares a socket with video.

**Forward** — An adb mapping from a host TCP port to a port inside the tablet's app process.

**HID passthrough** — Replaying the tablet's raw input report through `SendInput` for applications that open the digitiser directly.

**IddCx** — The Windows Indirect Display Driver model. The basis of the virtual monitor.

**Input packet** — The fixed 20-byte, packed struct that carries one pointer, touch or stylus sample.

**PT_PEN / PT_TOUCH** — Windows pointer device types. A synthetic pen and a ten-contact touch device are created at startup.

**SuperSpeed / SuperSpeed+** — USB 3.0 / 3.1 Gen 1 and USB 3.1 Gen 2 link speeds, as reported by the hub IOCTL.

**Synthetic pointer** — A pointer device created with `CreateSyntheticPointerDevice` and fed with `InjectSyntheticPointerInput`. It appears to Windows as real pen or touch hardware.

**Virtual display driver** — The IddCx driver that enumerates `CHOSHI_VDD_01` and gives the tablet a coordinate space, modes and DPI.
