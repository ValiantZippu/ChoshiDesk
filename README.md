<div align="center">

  <img src="res/choshi_logo.svg" height="120" style="border-radius: 20px;">

  # ChoshiDesk (澄視デスク)

  **Your tablet, wired to your desk.**

  Turn a phone or tablet into a real second screen for Windows with one USB-C
  cable. Draw on it with the tablet pen, touch it with ten fingers, and type on
  a keyboard plugged into the tablet. No account, no cloud, no relay.

  ![Version](https://img.shields.io/badge/version-v0.2.0-blue?style=for-the-badge&labelColor=000000&color=EDEDED)
  ![License](https://img.shields.io/badge/license-AGPL--3.0-green?style=for-the-badge&labelColor=000000&color=9E9E9E)
  ![Platforms](https://img.shields.io/badge/Windows%20%7C%20Android-1A1A1A?style=for-the-badge)

</div>

---

## What is ChoshiDesk?

ChoshiDesk gives your PC an extra screen using hardware you already own. Windows
sees a normal monitor: you can drag windows onto it, snap them, and run a pen
tablet app with real pressure and tilt. The tablet never needs an internet
connection, and the picture does not travel through a server.

It also keeps the remote-desktop features ChoshiDesk was forked from, so the
same app can still connect to another computer over your network when you need
that instead.

## Set up in three steps

1. **Install the second screen.** Open ChoshiDesk on Windows, go to **Home**,
   and press **Install**. Windows asks for administrator permission; approve it.
   Once it says **Installed**, you never have to do this again.
2. **Connect your device.** Plug in a USB-C cable that carries data (not a
   charge-only cable), turn on USB debugging on the phone or tablet, and open
   ChoshiDesk on it. The device appears in the sidebar by itself.
3. **Start the link.** Press **Add screen**. Windows adds a matching screen,
   the tablet shows the picture, and pen, touch and keyboard start working.

If something does not appear, press **Check again**; the app rescans the cable
and the screens.

## Why ChoshiDesk?

- **One cable, nothing else.** Video, audio, pen and keyboard share the USB-C
  cable. File transfer and charging keep working while the screen is shared.
- **A real monitor, not a window.** Each device gets its own Windows display,
  sized to that device's screen, so text stays sharp and snapping works.
- **Any phone or tablet.** The screen is matched to whatever the device
  reports, landscape or portrait, from a small phone to a 4:3 tablet. Several
  devices can be connected at once, each with its own screen and settings.
- **Pen and touch that feel native.** Window Ink receives pressure and tilt;
  multi-touch arrives as real touch contacts; a hub keyboard types on the PC.
- **Calm, monochrome UI.** Four themes: Black, Gray, Light and Sepia. No
  accent colours, no visual noise.

## Everyday controls

Select a device in the sidebar to open **Device**. Every setting there belongs
to that device alone:

- **Display and scaling** — match the tablet screen automatically, pick a
  resolution, change interface scale, refresh rate, extend or mirror, lock
  rotation.
- **Picture** — smart upscaling, static-frame crispness, and sharpness,
  contrast, black floor, gamma and saturation, with Standard, OLED pure black,
  Paper and Vivid art presets.
- **Stream and input** — automatic or manual bitrate, low-latency mode, input
  mode (pen with palm rejection, pen only, multi-touch), pressure curve, tilt,
  hover cursor, and whether the tablet or a hub keyboard types.

On the tablet, tap **Controls** on the home screen for the same picture and
input settings as a sheet.

## Downloads

| Platform | Package | Where |
|---|---|---|
| Windows | `ChoshiDesk-windows-x64-portable.zip` — unzip, run `ChoshiDesk.exe` in place | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |
| Android | `ChoshiDesk-android-arm64.apk` — `adb install` on the device | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |
| Developers | `choshi-generated-bridge.zip` — the generated Flutter bridge | [releases](https://github.com/ValiantZippu/ChoshiDesk/releases) |

Builds come from tags named `YYYY.MM.DD-release-vX.Y.Z`. The Windows build is
unsigned and the APK uses debug signing, so use them locally rather than from a
store.

## How it works, briefly

The tablet runs a small Android client that decodes the picture on its own
graphics hardware and sharpens it for the panel. Windows runs a virtual display
driver so the PC has a real extra monitor, and sends the pen, touch and
keyboard events back into Windows as native input. The two sides talk over a
forwarded USB connection, with a telemetry loop that keeps the picture quality
inside what the cable can carry.

A full developer description is in [`ARCHITECTURE.md`](ARCHITECTURE.md).

## Build from source

Prerequisites: Rust stable MSVC, Flutter 3.24.5, LLVM (`libclang.dll`), and
vcpkg with the manifest dependencies.

```powershell
$env:PATH = "C:\Users\<you>\.cargo\bin;<flutter>\bin;C:\Program Files\LLVM\bin;$env:PATH"
$env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
$env:VCPKG_ROOT = "C:\src\vcpkg"
```

```powershell
cargo test -p choshi-core          # engine tests
cargo check --lib                  # desktop engine
cd flutter
flutter pub get
flutter run -d windows             # desktop client
flutter build apk --release --target-platform android-arm64
```

The generated bridge is produced by CI and is intentionally not committed.

## Repository layout

| Path | What it is |
|---|---|
| `crates/choshi-core/` | Engine: device sessions, screen matching, bitrate, input records, display lock, sharp frames |
| `src/` | Desktop application and session runtime |
| `flutter/` | Flutter client for Windows and Android |
| `flutter/lib/desktop/choshi/` | Desktop shell, device controls |
| `flutter/lib/mobile/` | Android home and control sheet |
| `flutter/android/.../choshi/` | Hardware decoder and picture shader |
| `res/` | Brand art, icons, installer and driver assets |
| `website/` | Product site and documentation |

## Documentation

| Area | Location |
|---|---|
| Architecture | [`ARCHITECTURE.md`](ARCHITECTURE.md) |
| Engineering log | [`CHOSHI_DOCS.md`](CHOSHI_DOCS.md) |
| Product site | [`website/`](website/README.md) |
| Agent and build rules | [`AGENTS.md`](AGENTS.md) |

## Licence and upstream attribution

ChoshiDesk is free software under the **GNU Affero General Public License
v3.0**; see [`LICENCE`](LICENCE).

> Contains code from [RustDesk](https://github.com/rustdesk/rustdesk), © RustDesk
> contributors, also AGPL-3.0. Upstream copyright notices and licence
> obligations remain in every file that came from it, and internal crate, JNI
> and driver identifiers are kept so the encrypted session stack keeps working.

> This program is distributed in the hope that it will be useful, but **WITHOUT
> ANY WARRANTY**; without even the implied warranty of MERCHANTABILITY or
> FITNESS FOR A PARTICULAR PURPOSE. See the GNU AGPL for details.
