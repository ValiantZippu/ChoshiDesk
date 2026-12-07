# ChoshiDesk Master Feature Roadmap (150 Features)

## v0.2.0 — Core Domination (Current Release) ✅ COMPLETED
- [x] Discord/Notion UI Revamp & Typography Cleanup
- [x] 100% Brand Purge (No RustDesk/SuperDisplay traces)
- [x] Universal Multi-Device Engine (SessionRegistry, dynamic ports)
- [x] Guided Virtual Display Setup (UAC handling)
- [x] On-Device GPU Upscaler & Color Calibration (GLES 3.0)
- [x] Modern App (Flutter) + Legacy App (Java/GLES 2.0 for Android 2.3+)
- [x] Unified P2P Architecture (Host/Receiver modes)
- [x] Deskflow-Style KVM Hub (Edge-crossing, Focus modes, Arrangement Canvas)
- [x] Full Cross-Platform Packaging Matrix (Windows, Linux distros, Android ABIs)

## v0.3.0 — Pro Artist & Productivity (Next)
- [ ] **Seamless Audio Routing:** Stream PC audio directly to Android speakers (with toggle).
- [ ] **QR Code Wi-Fi Pairing:** Instant local network pairing without typing IPs.
- [ ] **Smart Window Rescue:** Move windows back to primary monitor on disconnect.
- [ ] **Floating Radial Shortcut Pill:** Draggable Android overlay (Undo, Redo, Modifier keys, Keyboard).
- [ ] **Custom Pressure Curve Graph:** Visual editor for stylus sensitivity.
- [ ] **Procreate-Style Gestures:** 2-finger Undo, 3-finger Redo, pinch-to-zoom.
- [ ] **Throw Window to Tablet:** Hotkey to instantly move the active Windows app to Android.
- [ ] **Clipboard Sync:** Bi-directional text/image copy-paste between PC and Android.
- [ ] **OLED Burn-In Guard:** Subtle pixel-shift and idle-dim for permanent tablet use.
- [ ] **1-Click Headless PC Mode:** Run Windows headless and use tablet as primary display.

## v0.4.0 — Hardware & Ecosystem Takeover
- [ ] **Stream Deck Macro Pad Mode:** Turn a phone into a tactile macro pad for OBS/Discord.
- [ ] **Phone as 4K Pro Webcam:** Stream Android camera to Windows virtual webcam.
- [ ] **Gyro Air-Mouse:** Use tablet gyroscope to orbit 3D models in Blender or steer in games.
- [ ] **Multi-PC KVM Switcher:** Hop tablet/pen between multiple paired PCs.
- [ ] **True 4:4:4 Full-Chroma Text Mode:** Crisp text for IDEs and terminals.
- [ ] **Virtual Ultrawide:** Stitch multiple tablets into one massive 32:9 monitor.
- [ ] **E-Ink Dithering Mode:** High-contrast grayscale for E-Ink Android tablets.
- [ ] **Custom Aspect-Ratio Letterboxing:** Clean cinema bars when mirroring to phones.

## v1.0.0 — God Mode & OS Integration
- [ ] **Zero-Config mDNS Discovery:** Auto-find PCs on the local network.
- [ ] **Dedicated System Telemetry Wall:** Turn old phone into a CPU/GPU/RAM dashboard.
- [ ] **Live OCR & Translator:** Extract text from the streamed PC screen natively.
- [ ] **Wacom Intuos Screenless Mode:** Turn off phone screen, use as a drawing pad.
- [ ] **Plugin/Shader Loader:** Custom .glsl post-processing shaders (CRT, LUTs).
- [ ] **CLI & WebSocket API:** Automate ChoshiDesk via PowerShell/Stream Deck.
- [ ] **10-Bit HDR10 Pipeline:** Wide-color gamut support.
- [ ] **Hardware AV1 Codec Support:** Next-gen encoding for lower bitrate.
- [ ] **100% Open-Source Manifesto:** No paywalls, no subscriptions, no telemetry.

---

# Implementation Priorities for v0.3.0

## 1. Audio Routing (WASAPI → Express Lane → Android)
- **Rust Side:** Add FFI function to capture Windows audio using WASAPI loopback mode
- **Express Lane:** Ensure audio chunk format fits within the 20-byte express lane protocol (or extend protocol)
- **Android Side:** AudioTrack integration to route incoming PCM audio to device speakers
- **UI Toggle:** Add "Stream Audio to Tablet" switch in the KVM Hub sidebar
- **Hardware Compatibility:** Test on x86_64 + arm64 Android architectures

## 2. QR Code Wi-Fi Pairing
- **Dependencies:** Add `qr_flutter` package to `flutter/pubspec.yaml`
- **Desktop App:** On launch, generate QR code containing `local_ip:port` using Flutter's `qr_flutter`
- **Android App:** Add "Scan QR" button using `mobile_scanner` package to parse QR and auto-connect
- **Connection Flow:** Scan QR → auto-fill IP/port fields → one-tap connect → save as trusted device
- **Fallback:** Manual IP entry still works for networks where QR scanning isn't possible

## 3. Smart Window Rescue
- **Rust Core:** When session disconnects, enumerate windows on virtual display using `EnumWindows`
- **Windows API:** Use `SetWindowPos` to move each window to primary monitor (monitorFromWindow, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE)
- **Session State:** Track window positions per-connected-device in the session registry
- **Reconnect Logic:** On reconnect, attempt to restore windows to their last known positions before disconnect
- **Error Handling:** Gracefully handle cases where windows can't be moved (minimized, owned by other sessions, etc.)

## 4. Clipboard Sync
- **Windows Side:** Hook `AddClipboardFormatListener` in `user32.dll` to monitor clipboard changes
- **Express Lane:** Send new clipboard text content over the express lane to Android (20-byte payload limit — chunk if needed)
- **Android Side:** Update Android clipboard via `ClipboardManager.setText()` when receiving from PC
- **Reverse Direction:** When Android clipboard changes, send text to PC over express lane
- **Format Support:** Text only initially; add image bitmap support in future iterations
- **Debouncing:** Add 500ms debounce to avoid flooding the express lane with rapid changes

---

# CI/CD Pipeline Fix Priority

## Remove All `continue-on-error: true` Flags
- **Current State:** Snap/Flatpak/AppImage/deb/rpm builds use `continue-on-error: true`
- **Required:** Remove all `continue-on-error` flags so failures are visible and fixable
- **Impact:** Builds must succeed or fail explicitly; no silent skips

## Linux Build Fixes
- **Dependencies:** Add `sudo apt-get install -y libfuse2 rpm dpkg-dev snapcraft flatpak flatpak-builder`
- **AppImage:** Ensure `fusermode` and `patchelf` are installed
- **deb:** Ensure `checkinstall` and `dpkg-dev` are available
- **rpm:** Ensure `rpmbuild` is available
- **snap:** Ensure `snapcraft` and `flatpak` runtimes are installed
- **flatpak:** Ensure `flatpak-builder` and GNOME SDKs are available

## Windows x86 Build Fixes
- **Rust Target:** Ensure `rustup target add i686-pc-windows-msvc` is called before building 32-bit binary
- **Inno Setup:** Point scripts to correct x86 output directory (`flutter/build/windows/x86/`)
- **7-Zip SFX:** Ensure 7-Zip version supports x86 portable executable generation
- **VC++ Redist:** Include or install Visual C++ 2015-2022 Redistributable as needed

## Android Legacy Build Fixes
- **Gradle:** Ensure `legacy-client/android/` runs `./gradlew assembleRelease`
- **APK Output:** Verify resulting APK is uploaded as artifact (not just debug signature)
- **ABIs:** Build for armeabi-v7a (Legacy) + arm64-v8a (Modern) + x86_64 (Emulators)

---

# Killer Features Implementation Status

| Feature | Status | Component |
|---|---|---|
| Audio Routing (WASAPI → Android) | ⬜ Planned | Rust FFI + Android AudioTrack |
| QR Code Wi-Fi Pairing | ⬜ Planned | qr_flutter + mobile_scanner |
| Smart Window Rescue | ⬜ Planned | EnumWindows + SetWindowPos |
| Clipboard Sync (Bi-directional) | ⬜ Planned | AddClipboardFormatListener + Express Lane |
| Floating Radial Shortcut Pill | ⬜ Planned | Android Draggable Overlay |
| OLED Burn-In Guard | ⬜ Planned | Pixel-shift + Idle-dim shader |
| 1-Click Headless PC Mode | ⬜ Planned | System service + virtual display init |

---

# Build & Test Commands

```bash
# Rust engine tests
cargo test -p choshi-core

# Flutter dart analyze
dart analyze

# Full CI pipeline (after fixes)
# .github/workflows/build-choshi.yml must be green for all platforms
```