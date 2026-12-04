<p align="center">
  <img src="res/choshi_logo.svg" alt="ChoshiDesk 澄視デスク" width="360"><br>
  <b>Your tablet, wired to your desk.</b>
</p>

ChoshiDesk (澄視デスク) turns an Android tablet into a wired, pen-accurate second
screen for Windows. One USB-C cable carries the pixels, the audio, the stylus
and the keyboard; no account, no relay and no cloud sit between the tablet and
the PC.

It is a cleanroom AGPL-3.0 fork of RustDesk, so the encrypted remote-desktop
path is still there — but the product is built around the cable.

```
  WINDOWS PC                                      ANDROID TABLET
  ┌───────────────────────────────────┐          ┌───────────────────────┐
  │  Flutter shell (choshi themes)    │          │  Flutter shell        │
  │  澄視 LINK card · rail · sidebar  │          │  澄視 SECOND SCREEN   │
  ├───────────────────────────────────┤          ├───────────────────────┤
  │  choshi-core                      │          │  choshi-core          │
  │   display_lock   sharp_frame      │          │   tablet_lane         │
  │   lane ───────┐   input_dispatch  │          │   telemetry ACK 50 ms │
  │   bitrate ◄───┘   stylus          │          │   input writer        │
  │   usb_bridge ── adb forward ──────┼──USB-C───┼── 127.0.0.1:7002      │
  ├───────────────────────────────────┤          ├───────────────────────┤
  │  upstream session / file transfer │          │  MediaCodec (LL)      │
  │  encryption / OIDC / tunnelling   │          │  SurfaceTexture       │
  │  virtual display CHOSHI_VDD_01    │          │  GLES 3.0 CAS/OLED    │
  └───────────────────────────────────┘          └───────────────────────┘
             tcp:7001 video + audio        tcp:7002 express input
```

## What it does

- **A real second monitor.** The `CHOSHI_VDD_01` IddCx display publishes a
  16:10 2560×1600 EDID, so Windows gives the tablet its own desktop area, DPI
  and mode list instead of mirroring the laptop panel.
- **Pen input Windows believes.** `CreateSyntheticPointerDevice` exposes a
  `PT_PEN` device with 4096 pressure levels, ±90° tilt, hover, barrel and
  eraser, plus a separate 10-contact `PT_TOUCH` device.
- **Two lanes, not one queue.** Video and audio use a bulk forward on
  `tcp:7001`; pen, touch, hub mouse and hub keyboard use a 20-byte
  little-endian record on `tcp:7002` with `TCP_NODELAY`.
- **A cable-aware bitrate.** The USB hub is queried through
  `IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2`. A USB 2.0 link caps near
  22 Mbps, USB 3.1 near 55 Mbps; a 50 ms telemetry ACK drives the AIMD
  controller inside that ceiling.
- **The tablet's own GPU.** Android decodes with low-latency `MediaCodec` into a
  `SurfaceTexture`, then a GLES 3.0 pass applies CAS sharpening, OLED black
  floor, contrast, gamma and saturation — adjustable live from the session pill.
- **Non-hijacking transport.** The link is plain `adb forward`, never AOA, so
  MTP file transfer in Explorer and ADB debugging keep working. A 500 ms
  watcher repairs the forwards after a replug.
- **A suite identity.** Four monochrome palettes (Black, Gray, Light, Sepia),
  Chiru only for display text, system/monospace for telemetry, and no Material
  ripples, FABs or accent hues.

## Quick start

### 1. Prepare Windows

1. Install or unzip the ChoshiDesk Windows build.
2. Install the virtual display driver once, with elevation.
3. Launch ChoshiDesk. The window shows the `澄視 LINK` card in the workspace.

### 2. Prepare the tablet

1. Install the ChoshiDesk APK.
2. Enable **Developer options → USB debugging**.
3. Connect the tablet to the PC with a **data-rated** USB-C cable. Accept the
   debugging prompt on the tablet.

### 3. Wired link

1. On the PC, open the `澄視 LINK` card and keep **WIRED** selected.
2. Press **Start ADB**. The card reports the cable speed, the express lane and
   the `CHOSHI_VDD_01` lock state.
3. Windows now has a second display. Choose a preset — `2560×1600`,
   `1920×1200` or `1280×800` — and drag windows onto the tablet.
4. Plug a keyboard or mouse into the tablet's USB-C hub if you want them
   forwarded to Windows.

### 4. Wi-Fi LAN (fallback)

Select **WI-FI** in the link card, then connect to this PC's ID from another
ChoshiDesk client. The wired path is the product; Wi-Fi uses the existing
RustDesk session stack over the LAN.

## Repository map

```
crates/choshi-core/      Rust engine: USB speed, AIMD, dual lane, display lock,
                         sharp-frame gate, synthetic pen/touch/HID
src/                     Desktop application and session runtime
  flutter_ffi.rs         choshi_* bridge surface
  platform/choshi_video.rs  Android JNI sink for encoded frames
  server/                Capture, encoding, audio, input, network
libs/                    Vendored upstream libraries (base, scrap, enigo,
                         clipboard, hbb_common, virtual_display, …)
flutter/                 Flutter client (Windows + Android)
  lib/common/choshi_theme.dart   4 palettes, Chiru token
  lib/common/widgets/choshi_suite.dart  flat suite primitives
  lib/desktop/           Rail, sidebar, 澄視 LINK workspace, session tabs
  lib/mobile/            Android home, remote ID, control pill
  lib/models/            choshi_express_input, choshi_shader_model, session models
  android/…/choshi/      MediaCodec + SurfaceTexture + GLES renderer
res/                     Brand art, icons, installers, virtual-display package
website/                 Static product site (python build.py)
docs/                    Upstream documentation and translations
```

`ARCHITECTURE.md` walks through every subsystem and the full directory tree.

## Build from source

### Prerequisites

- Rust stable MSVC (`x86_64-pc-windows-msvc`)
- Flutter 3.50+ / Dart 3.14+
- LLVM (`libclang.dll`) for the Windows bindings
- vcpkg with the manifest dependencies, for the root client

```powershell
$env:PATH = "C:\Users\<you>\.cargo\bin;<flutter>\bin;C:\Program Files\LLVM\bin;$env:PATH"
$env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
$env:VCPKG_ROOT = "C:\src\vcpkg"
```

### Engine tests

```powershell
cargo test -p choshi-core        # 40 tests
```

### Desktop client

```powershell
cargo check --lib                # needs VCPKG_ROOT
cd flutter
flutter pub get
flutter run -d windows
```

The native bridge (`flutter/lib/generated_bridge.dart`) is produced by CI
codegen from `src/flutter_ffi.rs`; it is intentionally not committed. New FFI
calls are matched with hand-written wrappers in `flutter/lib/web/bridge.dart`.

### Android client

```powershell
cd flutter
flutter build apk --release
```

The APK uses `com.valiantzippu.choshidesk` with the upstream `ffi` package kept
so the JNI exports still resolve. The Kotlin shader/decoder sources live under
`flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/`.

### Brand art and icons

```powershell
python res/generate_choshi_brand.py
```

The script downloads/uses Yuji Syuku (SIL OFL) outlines, writes the vector
`澄視` marks and rasterises the Windows ICO, Android launcher, notification and
website favicon sets.

### Website

```powershell
cd website
python build.py                  # -> website/dist
```

## Status

Milestones 1–4 are implemented in this tree: the express lane and synthetic
input, the hardware-ID display lock and 80 ms sharp pass, the Android native
decode + GLES shader, and the rebrand/suite UI. `cargo test -p choshi-core`
passes 40/40. Device verification on a Galaxy Tab S5e is still required, and the
Android Gradle build is blocked on this host by the installed Flutter plugin's
Gradle/AGP requirement. See `CHOSHI_DOCS.md` for the exact limits.

## Licence

ChoshiDesk is distributed under **AGPL-3.0**. See [LICENCE](LICENCE). The
upstream RustDesk copyright notices and AGPL obligations remain in the files
that came from it; attribution is kept on the website's Credits and License
pages.
