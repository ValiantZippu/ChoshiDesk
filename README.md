# ChoshiDesk (澄視デスク)

![Choshi Logo](assets/choshi_logo.svg)

A cleanroom rival fork of RustDesk (AGPL-3.0) built to outperform SuperDisplay, spacedesk and Parsec on Windows (`x86_64`) and Android (`arm64-v8a` / `armeabi-v7a`), while preserving 100% of RustDesk's encrypted remote desktop, file transfer, TCP tunnelling and OAuth/OIDC capabilities.

## Philosophy

- **No Material, no Chiru**: Monochrome, minimal UI. Body and telemetry use system/monospace faces.
- **Privacy-first**: No telemetry, no cloud, no telemetry.
- **Cross-platform**: Windows (`x86_64`), Android (`arm64-v8a` / `armeabi-v7a`), Linux, macOS.
- **Open-source**: AGPL-3.0 licensed, cleanroom reverse engineering of SuperDisplay.

## Features

- **Remote Desktop**: Encrypted remote desktop with file transfer and TCP tunneling.
- **KVM Hub**: Edge-switching focus modes (Local/Remote/Hybrid), drag-and-drop arrangement canvas.
- **Unified P2P**: Every app can be a Host or Receiver.
- **Legacy Client**: Native Java/XML with GLES 2.0 fallback.
- **Onboarding**: Guided setup for the virtual display driver.
- **RE Documentation**: Full Ghidra analysis and protocol specs of SuperDisplay.

## Licence and upstream attribution

ChoshiDesk is free software under the **GNU Affero General Public License v3.0**; see [`LICENCE`](LICENCE).

This is a 100% original project. No upstream branding, no telemetry, no cloud. Internal crate, JNI and driver identifiers are kept so the encrypted session stack keeps working.

This program is distributed in the hope that it will be useful, but **WITHOUT**
ANY WARRANTY**; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE. See the GNU AGFL for details.

## Quick Start

- **Windows**: Download `ChoshiDesk-windows-x64-portable.zip` or run the installer.
- **Android**: Download `ChoshiDesk-android-arm64.apk` or `ChoshiDesk-android-armeabi-v7a.apk`.
- **Linux**: Download `ChoshiDesk-x86_64.AppImage` or build from source.

## Build

See [`BUILDING.md`](BUILDING.md) for detailed build instructions.

## Documentation

- [`CHOSHI_DOCS.md`](CHOSHI_DOCS.md) - Milestone log and protocol specs
- [`00`-`09` REPORTS](reference/REPORT/) - Full reverse engineering documentation
- Website: https://choshidesk.com

---

ChoshiDesk is a 100% original open-source project under the AGPL-3.0 license.