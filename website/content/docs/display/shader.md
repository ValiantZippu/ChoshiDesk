---
title: Android GPU sharpening
description: How the tablet applies CAS, OLED contrast, black floor, gamma and saturation to the decoded frame.
---

The Windows side decides what to encode; the tablet decides how the decoded frame looks on its own panel. That split is deliberate. A Super AMOLED tablet has a different black floor and gamut from the desktop monitor, and a fixed encoder setting cannot suit both.

## Where the shader runs

Hardware H.264 and H.265 access units are handed to a Kotlin `MediaCodec` session with `KEY_LOW_LATENCY` set. The decoder renders into a `SurfaceTexture`, and a GLES 3.0 pass draws that texture into the Flutter surface. The shader is part of the presentation path, not a second copy of the frame:

- No read-back to CPU memory.
- No extra encode or decode step.
- The software decoder is skipped only after the native surface has presented its first frame.

## What the controls do

| Control | Range | What it changes |
| --- | --- | --- |
| Sharpness | 0.0 – 1.0 | Contrast-adaptive sharpening (CAS) strength; 0 disables it |
| Contrast | 0.5 – 1.5 | Distance between dark and light values after the black floor |
| Black floor | 0.0 – 0.15 | Lifts near-black video to match the panel; small values keep OLED blacks |
| Gamma | 0.7 – 1.4 | Mid-tone brightness without touching clipped white |
| Saturation | 0.0 – 1.5 | Colour weight; 0 is monochrome, 1 is the decoded image |

The defaults are sharpness 0.55, contrast 1.0, black floor 0.02, gamma 1.0 and saturation 1.0. They preserve the source image and let the panel do the rest.

## Changing a value live

The five sliders live in the tablet's floating control pill during a session. A change writes a volatile parameter block that the render thread reads once per draw, so dragging a slider never recreates the codec, the EGL context or the Flutter texture. A reset action returns every value to its default.

## Failure behaviour

A fatal GL or decoder error removes that display's native session and texture. The next encoded frame is handled by the software decoder on the existing path, so the session stays usable; the native surface is not recreated until the pipeline is started again. Recording always keeps the software decoder active, because the recorder reads the Flutter image rather than the GPU texture.

## Why not sharpen on the PC

Sharpening before encoding spends bits on detail the encoder may then discard, and it cannot react to the tablet's panel. Doing it after decode is free in bandwidth and visible immediately. The CAS pass is also where the OLED-specific black handling belongs: it is a property of the display, not of the desktop being streamed.
