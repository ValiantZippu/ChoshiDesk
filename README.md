<div align="center">

  <img src="res/choshi_logo.svg" height="120" style="border-radius: 20px;">

  # ChoshiDesk (澄視デスク)

  **Your tablet, wired to your desk.**

  A pen-accurate, wired second screen for Windows — one USB-C cable carries the
  pixels, the audio, the stylus and the keyboard. No account, no relay, no cloud.

  ![Version](https://img.shields.io/badge/version-v0.1.0-blue?style=for-the-badge&labelColor=000000&color=EDEDED)
  ![License](https://img.shields.io/badge/license-AGPL--3.0-green?style=for-the-badge&labelColor=000000&color=9E9E9E)
  ![Platforms](https://img.shields.io/badge/Windows%20%7C%20Android-1A1A1A?style=for-the-badge)

</div>

---

## What is ChoshiDesk?

ChoshiDesk (澄視デスク) — *"clear-vision desk"* — turns an Android tablet into a
real second monitor for a Windows PC over a single cable. Windows sees a genuine
display with its own EDID, desktop area, DPI and mode list, and the tablet's
stylus arrives in Windows as a `PT_PEN` device with 4096 pressure levels and
tilt, not as a synthesized mouse.

It is a cleanroom **AGPL-3.0** fork of [RustDesk](https://github.com/rustdesk/rustdesk),
so the encrypted remote-desktop, file-transfer, TCP-tunnelling and OIDC paths are
still present — but the product is built around the cable, not around the
internet.

**Monochrome identity** — four palettes (Black, Gray, Light, Sepia), Chiru for
display text only, system and monospace faces for telemetry. No Material, no
accent hues, no visual noise.

## Why ChoshiDesk?

Wireless second-screen apps compress the tablet's picture until text turns to
mush, add tens of milliseconds to every pen stroke, and own the USB port while
they do it. ChoshiDesk takes the cable seriously:

1. **Plug one USB-C cable.** Plain `adb forward` — never AOA — so MTP file
   transfer in Explorer and ADB debugging keep working while you draw.
2. **Windows gets a real monitor.** The `CHOSHI_VDD_01` display publishes a
   16:10 2560×1600 EDID, so windows can be dragged onto the tablet and snapped
   there like any other display.
3. **Draw.** Pen pressure, ±90° tilt, hover, barrel and eraser land in Windows
   Ink; ten fingers land as ten touch contacts; a hub keyboard types real Set 1
   scan codes.
4. **Stay sharp under load.** Input travels its own `TCP_NODELAY` lane, a 50 ms
   telemetry ACK drives an AIMD bitrate controller inside the measured USB
   ceiling, and a pen-up pass re-encodes the frame that stopped moving.

## Features at a Glance

Status legend: ✅ implemented · 🚧 partial / awaiting device verification · 📋 planned

### Wired & Wireless Second-Screen Engine

| Feature | Status | Notes |
|---|---|---|
| Dual-lane `adb forward` transport | ✅ | `tcp:7001` video + audio, `tcp:7002` express input with `TCP_NODELAY`; 500 ms replug watcher |
| Measured USB link speed | ✅ | SetupAPI + `IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2`; never guessed from a monitor or port index |
| Adaptive bitrate (AIMD) | ✅ | 50 ms telemetry ACK, 12.5% cut on congestion, 1% add after ten clean samples, hard-capped by the cable |
| Virtual display lock | ✅ | `CHOSHI_VDD_01` 16:10 2560×1600 EDID, anchored by PnP hardware ID instead of a numeric index |
| 16:10 resolution presets | ✅ | 2560×1600, 1920×1200, 1280×800 through `ChangeDisplaySettingsExW` |
| Static sharpness pass | ✅ | Pen-up / >80 ms idle re-encodes the cached frame at full quality |
| Wi-Fi LAN session | ✅ | Existing RustDesk session stack over the LAN, as a fallback |

### Windows Desktop Suite

| Feature | Status | Notes |
|---|---|---|
| Synthetic pen | ✅ | `CreateSyntheticPointerDevice` `PT_PEN`, 4096 → 1024 pressure, ±90° tilt, hover, barrel, eraser |
| Ten-point touch | ✅ | `PT_TOUCH`, ten simultaneous contacts |
| USB-hub mouse | ✅ | Absolute virtual-desktop `SendInput`, wheel mid-drag keeps the held button |
| USB-hub keyboard | ✅ | USB HID usage → Windows Set 1 scan code, autorepeat-safe, held keys released on unplug |
| `澄視 LINK` command card | ✅ | Cable badge, express target, panel state, Start/Stop ADB, rescan, pen test, relock |
| Suite shell | ✅ | 60 px node rail, 286 px collapsible sidebar, flat monochrome surfaces |
| Four monochrome palettes | ✅ | Black (default), Gray, Light, Sepia; `NoSplash` everywhere |
| Branded installer assets | ✅ | Icons, MSI strings, desktop entries (unsigned in releases) |

### Android Tablet Client

| Feature | Status | Notes |
|---|---|---|
| Low-latency `MediaCodec` decode | 🚧 | `KEY_LOW_LATENCY`, `SurfaceProducer` → `SurfaceTexture`; compile-verified, needs the S5e |
| GLES 3.0 CAS + OLED pass | 🚧 | Five live sliders: sharpness, contrast, black floor, gamma, saturation |
| `澄視 SECOND SCREEN` home | ✅ | USB / Wi-Fi hero cards, 16:10 telemetry, monochrome remote-ID field |
| Draggable control pill | ✅ | Auto-hiding overlay, five shader sliders, Pen/Touch and Virtual/Hub keyboard switches |
| Express input writer | ✅ | Pen, raw multi-touch, absolute mouse, wheel and hub-key records |
| arm64-v8a release APK | ✅ | Built by `ChoshiDesk Build & Release`; v0.1.0 artifact on Releases |

### Preserved Remote Desktop Core

| Feature | Status | Notes |
|---|---|---|
| Encrypted sessions | ✅ | RustDesk protocol, end-to-end encryption unchanged |
| File transfer | ✅ | Upstream implementation, untouched |
| TCP tunneling | ✅ | Upstream implementation, untouched |
| OAuth / OIDC sign-in | ✅ | Upstream implementation, rebranded issuer name |
| Hardware codecs | ✅ | `--hwcodec`, `--vram` renderers |
| Localization | ✅ | 30+ languages; the four Choshi theme names added to each |
| iOS / macOS / Linux targets | 📋 | Out of scope for this fork |

## Architecture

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

`ARCHITECTURE.md` walks every module, protocol field and call path.

## Downloads

| Platform | Package | Where |
|---|---|---|
| Windows | `ChoshiDesk-windows-x64-portable.zip` — unzip, run `ChoshiDesk.exe` in place | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |
| Android | `ChoshiDesk-android-arm64.apk` — `adb install` on the tablet | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |
| Developers | `choshi-generated-bridge.zip` — `flutter_rust_bridge` output for this build | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |

Releases are built by `ChoshiDesk Build & Release` from tags named
`YYYY.MM.DD-release-vX.Y.Z`. The Windows build is unsigned and the APK uses the
debug signing config: both are for local installation, not stores.

## Quick Start (Development)

Prerequisites: Rust stable MSVC, Flutter 3.24.5, LLVM (`libclang.dll`), and vcpkg
with the manifest dependencies for the root client.

```powershell
$env:PATH = "C:\Users\<you>\.cargo\bin;<flutter>\bin;C:\Program Files\LLVM\bin;$env:PATH"
$env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
$env:VCPKG_ROOT = "C:\src\vcpkg"
```

```powershell
# Engine tests (40 tests, no vcpkg needed)
cargo test -p choshi-core

# Desktop client
cargo check --lib                 # needs VCPKG_ROOT
cd flutter
flutter pub get
flutter run -d windows

# Android client (arm64 tablet)
flutter build apk --release --target-platform android-arm64

# Website
cd ../website
python build.py                   # -> website/dist

# Brand art and icon set
python res/generate_choshi_brand.py
```

The native bridge (`flutter/lib/generated_bridge.dart`) is generated by CI from
`src/flutter_ffi.rs` and is intentionally not committed. New FFI calls get
hand-written Dart wrappers; web counterparts live in `flutter/lib/web/bridge.dart`.

## Repository Layout

| Path | What it is |
|---|---|
| `crates/choshi-core/` | Rust engine: USB speed, AIMD bitrate, dual lane, display lock, sharp-frame gate, synthetic pen/touch/HID |
| `src/` | Desktop application and session runtime; `flutter_ffi.rs` is the `choshi_*` bridge surface |
| `src/server/` | Capture, encoding, audio, input and network services |
| `libs/` | Vendored upstream libraries (`base`, `scrap`, `enigo`, `clipboard`, `hbb_common`, `virtual_display`, …) |
| `flutter/` | Flutter client for Windows and Android |
| `flutter/lib/common/choshi_theme.dart` | The four palettes, Chiru token, `NoSplash` |
| `flutter/lib/desktop/` | Rail, sidebar, `澄視 LINK` workspace, session tabs |
| `flutter/lib/mobile/` | Android home, remote ID, control pill |
| `flutter/android/…/choshi/` | `MediaCodec` → `SurfaceTexture` → GLES renderer |
| `res/` | Brand art, icons, installer assets, virtual-display package |
| `website/` | Static product site (Python build) |
| `.github/workflows/` | `build-choshi.yml` (build + release) and upstream `ci.yml` |

## Documentation

| Area | Location |
|---|---|
| 🏛️ Architecture | [`ARCHITECTURE.md`](ARCHITECTURE.md) — every subsystem and the task → file index |
| 📋 Engineering log | [`CHOSHI_DOCS.md`](CHOSHI_DOCS.md) — what is done, what is verified, known limits |
| 🌐 Product site | [`website/`](website/README.md) — docs, Q&A, roadmap, install guides |
| 🤖 Agent mandate | [`AGENTS.md`](AGENTS.md) — suite conventions and hard rules |
| 🔧 Upstream guide | RustDesk architecture, build and localization notes in [`AGENTS.md`](AGENTS.md) |

## Licence & Upstream Attribution

ChoshiDesk is free software under the **GNU Affero General Public License v3.0**.
See [`LICENCE`](LICENCE).

> Contains code from [RustDesk](https://github.com/rustdesk/rustdesk), © RustDesk
> contributors, also AGPL-3.0. The upstream copyright notices and licence
> obligations remain in every file that came from it; the crate name, JNI
> exports and `RustDeskIddDriver` identifier are intentionally left unchanged so
> the encrypted session stack keeps working.

> This program is distributed in the hope that it will be useful, but **WITHOUT
> ANY WARRANTY**; without even the implied warranty of MERCHANTABILITY or
> FITNESS FOR A PARTICULAR PURPOSE. See the GNU AGPL for details.
