# ChoshiDesk architecture

This document is the map of the repository: what each directory owns, how a
frame and a pen sample travel from the Windows desktop to the tablet, and where
to make a change without disturbing the upstream RustDesk path.

Read `CHOSHI_DOCS.md` for the chronological engineering log and the exact
verification results. This file describes the system as it is built.

---

## 1. Two applications, one protocol

ChoshiDesk is two processes that speak a shared protocol over USB:

- the **Windows client** owns the virtual monitor, screen capture, encoding,
  the `adb` transport and Windows input injection;
- the **Android client** decodes the stream, presents it through a GLES shader
  and sends input and telemetry back.

Both sides build `crates/choshi-core`. The crate is deliberately independent of
the Flutter UI and of the session runtime, so its logic is unit-testable
without a tablet or a Windows session.

```
Windows client                                   Android client
┌──────────────────────────────────────┐        ┌──────────────────────────────────┐
│ flutter/lib (rail, 澄視 LINK, tabs)  │        │ flutter/lib (home, pill, remote) │
│        │ model / FFI calls           │        │        │ platform channel        │
│        ▼                             │        │        ▼                        │
│ src/flutter_ffi.rs  choshi_*         │        │ ChoshiVideoPlugin (Kotlin)       │
│        │                             │        │        │                        │
│ crates/choshi-core                   │        │        │ MediaCodec → SurfaceTexture
│  display_lock  sharp_frame           │        │        │ → GLES 3.0 CAS/OLED     │
│  lane ◄── telemetry ─────────────────┼──┐     │        │                        │
│  bitrate  input_dispatch  stylus     │  │     │ tablet_lane ── ACK + input ──────┼──┐
│  usb_bridge ── adb forward ──────────┼──┼─────┼─ tcp:7001 video / tcp:7002 input│  │
└──────────────────────────────────────┘  └─────┴──────────────────────────────────┘  │
                                                                                        │
                              the same USB-C cable is both paths ◄──────────────────────┘
```

### Link establishment

1. The tablet is connected over USB and authorised for ADB.
2. `usb_bridge` installs `adb forward tcp:7001 tcp:7001` and
   `adb forward tcp:7002 tcp:7002`, removing stale forwards first.
3. The desktop starts `lane`, which connects to `127.0.0.1:7002`, sets
   `TCP_NODELAY` and reads telemetry frames.
4. The Android app starts `tablet_lane`, which listens on `127.0.0.1:7002`,
   accepts the desktop socket and samples the path every 50 ms.
5. The desktop starts the video session on `tcp:7001` through the normal
   RustDesk session stack; the express socket stays independent.
6. `display_lock` enables hardware-ID anchoring while the wired link is on.

The 500 ms watcher inside `usb_bridge` repairs the forwards after a cable
replug. `choshi_adb_stop` stops the lane, the forwards and display anchoring.

---

## 2. Wire format

Every express message is exactly **20 bytes, little-endian**, with no length
prefix. `crates/choshi-core/src/input_lane.rs` is the single definition.

| Offset | Size | Field | Meaning |
| --- | --- | --- | --- |
| 0 | 1 | `kind` | 0 pen, 1 touch, 2 mouse, 3 key, 4 telemetry |
| 1 | 1 | `flags` | hover, contact begin/end, release, extended, wheel, absolute |
| 2 | 1 | `pointer_id` | touch/stylus contact identity |
| 3 | 1 | `buttons` | left/right/middle, pen barrel, eraser |
| 4 | 2 | `x` | tablet pixel or absolute desktop position |
| 6 | 2 | `y` | tablet pixel or absolute desktop position |
| 8 | 2 | `pressure` | native 4096-level value |
| 10 | 2 | `tilt_x` / `tilt_y` | signed degrees |
| 12 | 4 | `delta_x` / `delta_y` | relative hub-mouse motion |
| 16 | 2 | `scan_code` | Windows Set 1 scancode for keys |
| 18 | 2 | `timestamp_ms` | tablet timestamp, wraps |

Telemetry uses the same 20-byte envelope with kind `4`:

```
seq: u16 | rtt_ms: u16 | queue_delay_ms: u16 | loss_permille: u16 | 12 zero bytes
```

`decode_express` dispatches into `ExpressFrame::Input` or
`ExpressFrame::Telemetry`. `ExpressFrameReader` reassembles TCP reads that split
or coalesce records and drops a corrupt record without growing the buffer.

---

## 3. Directory map

```
ChoshiDesk/
├── crates/choshi-core/            Rust engine shared by desktop and tablet
│   └── src/
│       ├── lib.rs                 EngineReport, ChoshiError
│       ├── usb_inspector.rs       SetupAPI hub enumeration + link speed
│       ├── usb_bridge.rs          adb forward transport + replug watcher
│       ├── bitrate.rs             AIMD controller (50 ms ACK, USB ceiling)
│       ├── lane.rs                Desktop express socket + target_kbps()
│       ├── tablet_lane.rs         Android express listener + ACK + input
│       ├── input_lane.rs          20-byte packet, telemetry, stream reader
│       ├── input_dispatch.rs      Packet → pen/touch/mouse/key injection
│       ├── stylus.rs              CreateSyntheticPointerDevice + SendInput
│       ├── display_lock.rs        PnP-ID monitor lock + resolution presets
│       └── sharp_frame.rs         80 ms idle gate for one refinement pass
├── src/                           Desktop application
│   ├── flutter_ffi.rs             choshi_* FFI surface used by Flutter
│   ├── client.rs                  Session client; Android native decode hook
│   ├── client/io_loop.rs          Video queue counters for telemetry
│   ├── server/
│   │   ├── video_service.rs       Capture, encoding, anchored display index
│   │   ├── video_service/static_refresh.rs  Sharp-frame repeat budget
│   │   ├── video_qos.rs           Express target as an extra encoder ceiling
│   │   └── display_service.rs     Publishes displays in anchored order
│   ├── platform/
│   │   ├── choshi_video.rs        Android JNI sink for encoded access units
│   │   └── windows.rs             Win32 helpers, service, injection plumbing
│   ├── lang.rs                    APP_NAME substitution for every translation
│   └── lang/                      Template + translated key files
├── libs/                          Vendored/upstream libraries
│   ├── base/                      Client config keys, message proto, fs
│   ├── hbb_common/                Rendezvous proto, sockets, shared config
│   ├── scrap/                     Screen capture (DXGI/Wayland/…)
│   ├── enigo/                     Input simulation helper
│   ├── clipboard/                 Clipboard transport
│   └── virtual_display/           IddCx driver loader and package
├── flutter/                       Flutter client
│   ├── lib/common.dart            Theme construction, shared helpers
│   ├── lib/common/choshi_theme.dart     4 palettes + Chiru token
│   ├── lib/common/choshi_links.dart     Canonical project URLs
│   ├── lib/common/widgets/choshi_suite.dart  Flat UI primitives
│   ├── lib/desktop/pages/desktop_home_page.dart  Rail + sidebar + LINK card
│   ├── lib/mobile/pages/home_page.dart           Android rail shell
│   ├── lib/mobile/pages/connection_page.dart     Hero + remote ID
│   ├── lib/mobile/pages/remote_page.dart         Session + shader pill
│   ├── lib/mobile/widgets/choshi_shader_panel.dart
│   ├── lib/models/choshi_express_input.dart      Tablet input writer
│   ├── lib/models/choshi_shader_model.dart       Shader channels/state
│   ├── lib/web/bridge.dart        Hand-written Web counterparts
│   ├── android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/
│   │   ├── ChoshiVideoPlugin.kt   Registers the platform channel
│   │   ├── ChoshiVideoPipeline.kt Creates one session per display
│   │   ├── ChoshiVideoSession.kt  Frame queue + decoder lifecycle
│   │   ├── ChoshiVideoDecoder.kt  Low-latency MediaCodec
│   │   ├── ChoshiGlRenderer.kt    EGL + GLES 3.0 CAS/OLED pass
│   │   └── ChoshiShaderParams.kt  Volatile uniforms
│   ├── assets/                    Chiru, icons, brush marks
│   └── windows/runner/            Windows entry point and app icon
├── res/                           Brand art, tray/app icons, MSI, packages
│   └── generate_choshi_brand.py   Reproducible brush-mark/icon generator
├── website/                       Static product site (Jinja + Markdown)
│   ├── config/                    Site, themes, navigation, roadmap
│   ├── content/                   Pages, docs, FAQ
│   ├── templates/                 Layouts and partials
│   ├── assets/                    Tokens, CSS, Chiru, brush logo
│   └── build.py                   python build.py → dist/
├── docs/                          Upstream technical docs and README copies
├── reference/                     Read-only visual references (not shipped)
├── CHOSHI_DOCS.md                 Living engineering log
├── ARCHITECTURE.md                This file
└── README.md                      Product overview and quick start
```

`target/`, `flutter/build/`, `website/dist/` and the generated bridge are build
outputs. Never treat them as source.

---

## 4. choshi-core modules

### `usb_inspector`

Enumerates `GUID_DEVINTERFACE_USB_HUB` through SetupAPI and asks each hub for
the node connection information. The speed comes from
`IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2`; the older `..._EX` speed
field is a fallback. Android vendor IDs are matched with Samsung first.

`UsbLinkSpeed::recommended_bitrate_kbps()` is the hard ceiling:

| Speed | Ceiling |
| --- | --- |
| Low / Full | 4 000 kbps |
| High (USB 2.0) | 22 000 kbps |
| SuperSpeed (USB 3.x Gen 1) | 55 000 kbps |
| SuperSpeed+ (Gen 2) | ≥ 55 000 kbps |
| Unknown | 8 000 kbps |

The UI badge uses the same enum; it never infers speed from a port or monitor
number.

### `bitrate`

`BitrateController` consumes one ACK per 50 ms:

- congested sample (loss ≥ 2%, queue ≥ 60 ms or RTT ≥ 150 ms) → cut 12.5%;
- clean sample (loss ≤ 0.5%, queue ≤ 20 ms, RTT ≤ 80 ms) → grow only after ten
  clean samples, by 1% of the ceiling per ACK;
- anything between → hold and restart the streak.

A session starts at 60% of the recommendation, never falls below
`max(ceiling/10, 500)` kbps, and never exceeds the ceiling. A non-zero target
from `lane::target_kbps()` is fed into `src/server/video_qos.rs` as an extra
ceiling; when no telemetry arrives, the upstream delay controller runs exactly
as before.

### `lane` and `tablet_lane`

`lane` owns the desktop end: connect to the forwarded port, set
`TCP_NODELAY`, read telemetry with a 250 ms timeout, reconnect after a replug,
and republish `0` after four silent ACK intervals.

`tablet_lane` owns the tablet end: bind before spawning the worker, accept one
desktop, set `TCP_NODELAY`, read socket RTT from `TCP_INFO`, take queue delay
and drop counters from the video pipeline, and write one ACK every 50 ms. It is
compiled only on Android and under `cfg(test)`.

`send_input` writes express records back over the same socket.

### `input_dispatch` and `stylus`

`input_dispatch` translates each express packet into a Windows call and keeps
the multi-touch contact set between records:

- pen → `PT_PEN` injection, pressure 4096 → 1024, tilt clamped to ±90°,
  hover/barrel/eraser mapped to pen flags;
- touch → up to ten `PT_TOUCH` contacts;
- hub mouse → absolute virtual-desktop `SendInput` when `flags::ABSOLUTE`, or
  relative motion with diffed buttons; wheel-only records never release a held
  button;
- hub keyboard → Windows Set 1 scancode through `SendInput`, with extended-key
  flags. Repeats are suppressed because Windows autorepeats the injected
  keydown. The dispatcher remembers held keys and lifts them on lane teardown,
  so unplugging mid-chord cannot leave Ctrl or Alt stuck.

### `display_lock`

`DisplayAnchors` maps the published display index to a monitor's PnP hardware
ID instead of its numeric position. The `CHOSHI_VDD_01` panel claims slot 0
when it first appears; an HDMI or USB-C monitor appended later goes to the next
slot without moving the tablet. The module also enumerates monitors, chooses a
lock target by hardware ID (device name as fallback), and applies a resolution
preset with `ChangeDisplaySettingsExW`.

`set_resolution` is a Windows-only call; on other platforms the crate returns
`ChoshiError::Unsupported`. Anchoring is inert until `choshi_adb_start` enables
it.

### `sharp_frame`

`SharpFrameGate` is fed every express input record. After 80 ms of silence it
reports exactly one request and rearms on new input. `video_service` consumes
it only in the `WouldBlock` arm and reopens the static-refresh repeat budget,
so the cached pen-up frame is encoded once at full quality. No timer runs per
tick, and nothing is requested before the first encoded frame.

---

## 5. Input path

```
stylus / touch / USB hub
        │ Flutter pointer, raw touch or hardware key event
        ▼
flutter/lib/models/input_model.dart
        │ while the express lane is connected
        ▼
flutter/lib/models/choshi_express_input.dart
        │ 20-byte record over tcp:7002
        ▼
choshi-core::lane  →  input_dispatch  →  stylus  →  Windows
```

While the lane is `connected`, `InputModel` writes express records and skips
the upstream `sessionSendMouse`; the touch gesture recognizers are suspended so
Windows does not receive a second, synthesized pointer stream. With no desktop
connected, every branch is the previous RustDesk behavior.

The tablet writes pen and touch in tablet pixels. The desktop maps the wired
second screen's rectangle onto the Windows virtual desktop for absolute mouse
records, and uses display-relative coordinates for pen/touch.

---

## 6. Display and sharpness

Capture is driven by `src/server/display_service.rs` and
`src/server/video_service.rs`. With anchoring enabled:

- `display_service` publishes `all[order[i]]`, the anchored permutation;
- `video_service::get_capturer_monitor` maps the requested published index
  back to the raw capture index;
- `check_display_changed` receives the published `display_idx`, matching the
  index space of `SYNC_DISPLAYS`.

When anchoring is off, the permutation is the identity, so the upstream path is
unchanged.

The sharp pass lives in `static_refresh.rs`: it does not restart capture and
does not add a per-tick timer. It only asks the existing repeat budget for one
more encode of the current dirty rectangle.

---

## 7. Android video pipeline

```
Rust video thread
  │ encoded H.264/H.265 access unit (direct ByteBuffer)
  ▼
src/platform/choshi_video.rs  (JNI)
  ▼
ChoshiVideoPlugin → ChoshiVideoPipeline → ChoshiVideoSession
  ▼
ChoshiVideoDecoder (MediaCodec, KEY_LOW_LATENCY on API 30+)
  ▼
SurfaceTexture
  ▼
ChoshiGlRenderer (EGL + GLES 3.0, CAS + OLED + gamma + saturation)
  ▼
SurfaceProducer / Flutter Texture
```

Key behavior:

- The pipeline creates one session per display on the platform thread, so
  `SurfaceProducer` is never created from Rust's video thread.
- Before the first keyframe the session accepts and drops frames without
  configuring the codec, so a native start in the middle of a GOP cannot
  initialise `MediaCodec` from a P-frame.
- Rust keeps the software decoder active until Kotlin reports that display's
  first successful `eglSwapBuffers`; recording always keeps the software path.
- The five shader parameters are read once per draw from a volatile block, so a
  slider never recreates the surface, codec or context.
- A fatal GL/decoder error removes the native session and falls back to the
  software decoder on the next `pushFrame`.

`flutter/lib/models/choshi_shader_model.dart` owns the channel, the clamped
setters and the coalescing of slider bursts. `ChoshiShaderPanel` is the
draggable, auto-collapsing control pill in a session.

---

## 8. Flutter UI architecture

### Tokens

`flutter/lib/common/choshi_theme.dart` defines the only four palettes:

| Mode | Background | Surface | Border | Ink |
| --- | --- | --- | --- | --- |
| Black (default) | `#000000` | `#0A0A0A` | `#262626` | `#F2F2F2` |
| Gray | `#141414` | `#1E1E1E` | `#333333` | `#F0F0F0` |
| Light | `#F5F5F5` | `#FFFFFF` | `#DCDCDC` | `#1A1A1A` |
| Sepia | `#F4ECD8` | `#E9DEC4` | `#CDBE9F` | `#2C241B` |

Read `ChoshiPalette.of(context)`. There is no accent wheel and no color picker.

Chiru (`ChoshiFonts.chiru`) is display/brand only. Its file maps `· – — − ◐ ✓ •`
to empty glyphs, and Flutter cannot split a family by unicode range, so body
copy, translations and telemetry stay on system/monospace faces.

### Desktop

`desktop_home_page.dart` builds:

- a 60 px Discord-style rail: brand mark, LINK toggle, rescan, theme cycle,
  settings, service state dot;
- a collapsible 286 px sidebar with the machine ID, password, tips and help
  cards;
- a `澄視 LINK` command card above the classic connection page, with USB link,
  express lane and panel metrics, wired/Wi-Fi segments, Start/Stop ADB,
  rescan, pen test, relock, and the `2560×1600` / `1920×1200` / `1280×800`
  presets.

Polling is deliberately split: USB every 1 s, ADB every 1.5 s, lane every 2.5 s
and monitors every 5 s, all on the existing 500 ms UI tick. The card falls back
to the incoming-only layout when the client is configured that way.

### Android

- `home_page.dart` replaces the Material `BottomNavigationBar` with a flat
  `ChoshiMobileRail` (LINK, CHAT, SHARE, SETTINGS) and a brand header.
- `connection_page.dart` shows the `澄視 SECOND SCREEN` hero with USB and
  Wi-Fi cards, the remote ID field, and the `REMOTE DESKTOPS` section.
- `remote_page.dart` drops the Material FAB and accent bottom bar, uses the
  palette for the session toolbar, and mounts `ChoshiShaderPanel`.
- `choshi_shader_panel.dart` is the draggable pill: five sliders, Pen/Touch,
  Virtual/Hub keyboard, toolbar toggle and disconnect. It collapses to a small
  handle after seven idle seconds and stays draggable.

### Shared primitives

`flutter/lib/common/widgets/choshi_suite.dart` provides the brand mark/lockup,
section labels, hairlines, cards, mono telemetry, dots, pill buttons, icon
buttons, rail items, sidebar rows and segmented controls. They use
`GestureDetector` and animated containers rather than Material ink.

---

## 9. Branding and packaging

- `initialize()` sets `APP_NAME = "ChoshiDesk"` before the custom-client config
  loads. `lang::translate` substitutes the brand token in every translation,
  and the fork gets its own config/log/data paths.
- Internal identifiers stay: the `rustdesk` crate/lib name, `RustDeskIddDriver`,
  the `ffi` package and JNI exports. Changing them would break linking.
- `res/generate_choshi_brand.py` regenerates the `澄視` vector marks, Windows
  ICO, tray icon, Android launcher/adaptive/notification assets, Flutter logo
  assets and website favicons from Yuji Syuku outlines.
- The MSI preprocessor defaults to the ChoshiDesk name and manufacturer;
  Windows `Runner.rc` carries the product metadata; the Linux desktop entries
  use the ChoshiDesk display name while keeping the executable name.
- Legal attribution remains in `LICENCE`, `website/content/pages/credits.md`
  and `license.md`.

---

## 10. Website

`website/build.py` is a small static generator:

- `config/` holds site metadata, themes, navigation, roadmap and docs sections;
- `content/` holds Markdown pages, docs and FAQ entries;
- `templates/` holds Jinja layouts and partials;
- `assets/` holds the token CSS, scripts, Chiru and the brush brand art;
- `dist/` is generated and should be rebuilt, not hand-edited.

The site mirrors the app tokens: four themes, Chiru with a `unicode-range`
split for punctuation, and the same monochrome geometry. Build with:

```powershell
cd website
python build.py
```

---

## 11. Where to change what

| Task | Start here |
| --- | --- |
| USB speed / cable badge | `crates/choshi-core/src/usb_inspector.rs` |
| Bitrate behavior | `crates/choshi-core/src/bitrate.rs`, `src/server/video_qos.rs` |
| Express socket / telemetry | `lane.rs`, `tablet_lane.rs`, `input_lane.rs` |
| Pen/touch/key injection | `input_dispatch.rs`, `stylus.rs` |
| Monitor lock / presets | `display_lock.rs`, `src/server/display_service.rs` |
| Sharp idle frame | `sharp_frame.rs`, `video_service/static_refresh.rs` |
| Android decode / shader | `flutter/android/.../choshi/`, `src/platform/choshi_video.rs` |
| Desktop rail / LINK card | `flutter/lib/desktop/pages/desktop_home_page.dart` |
| Android home / pill | `flutter/lib/mobile/pages/`, `mobile/widgets/choshi_shader_panel.dart` |
| Palettes / typography | `flutter/lib/common/choshi_theme.dart` |
| Flat primitives | `flutter/lib/common/widgets/choshi_suite.dart` |
| Brand art / icons | `res/generate_choshi_brand.py` |
| Website | `website/config/`, `website/content/`, `website/templates/` |
| New FFI call | `src/flutter_ffi.rs` + `flutter/lib/web/bridge.dart` |

---

## 12. Verification and known limits

- `cargo test -p choshi-core` → 40 tests.
- The root `cargo check --lib` needs `VCPKG_ROOT`; without it `libs/scrap/build.rs`
  stops before compiling ChoshiDesk code.
- The native bridge (`flutter/lib/generated_bridge.dart`) is CI-generated and
  absent locally, so a full `flutter analyze` cannot resolve `bind`. New UI is
  checked with `dart format` and targeted analysis where the import graph
  allows it.
- The Android Gradle build is blocked on this host by the installed Flutter
  plugin requiring Gradle ≥ 9.3.1 while the project pins AGP 8.10.1; the Kotlin
  sources are compiled separately with `kotlinc`.
- No tablet is attached to this host. Touch/pen/keyboard mapping, the native
  decoder and the shader are compile/inspection-verified only.
- `ChoshiAudio` (the virtual render endpoint) remains outside this repository
  until a signed driver/APO exists.
- RustDesk's encrypted remote desktop, file transfer, TCP tunneling and
  OAuth/OIDC paths are preserved; the Choshi hooks are inert when the wired
  link is off.
