---
title: Does pressure and tilt really work?
category: The pen
---

Yes, when the tablet reports them. The stylus samples are injected through a synthetic `PT_PEN` device with 4096 pressure levels, X and Y tilt, barrel button and eraser, so applications that read Windows Ink see a real pen.

If pressure is missing, the tablet is probably sending a touch contact rather than a stylus sample — check the tablet's stylus settings. If a specific drawing app sees nothing at all, it may be reading raw HID; ChoshiDesk has a passthrough for that case.
