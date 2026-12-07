# ChoshiDesk (澄視デスク) — Engineering Log

> Living document. Read this first when resuming. Keep it short.

## Status

**Milestone 4 is complete in the tree.** The product is ChoshiDesk end to end:
brush `澄視` art and platform icons, the desktop rail/sidebar/`澄視 LINK`
command card, the Android `澄視 SECOND SCREEN` home and draggable shader pill,
four monochrome palettes, a fully rebranded website and the new README /
ARCHITECTURE guides. `cargo test -p choshi-core` remains 40/40. The remaining
work is real-device verification and the environment limits recorded below.

**Step 1 of the execution queue is complete.** A USB-hub keyboard on the tablet
now travels the express lane as real Windows Set 1 scan codes, the monitor lock
keeps the published display index bound to the panel's PnP hardware ID while the
wired link is active, and an 80 ms pen-up/mouse-idle gate asks the video service
for one sharp refinement pass. `cargo test -p choshi-core` passes 40 tests. The
root `cargo check --lib` now resolves every git dependency but stops in
`libs/scrap/build.rs` because `VCPKG_ROOT` is not installed on this host;
Flutter/Android behaviour remains inspection-verified only (the native bridge is
gitignored and codegen is disallowed locally).

**Website complete (first pass).** `cd website && python build.py` renders the
30-page site into `website/dist`; the landing, docs and Q&A are visually
reviewed. The same token layer now drives the app: four palettes, a four-mode
picker and a monochrome accent (Dart only — the generated bridge is absent, so
nothing Dart-side has been analyzed here).

**Phase 2 started with the bitrate core** (the public roadmap lists the
telemetry/bitrate work under its Phase 3; it was pulled ahead by request).
`choshi-core` now carries the 50 ms telemetry-ACK AIMD controller with the USB
recommendation as a hard ceiling, the 20-byte telemetry frame, the stream
reader that reassembles split or coalesced reads, and the desktop end of the
express socket (`lane`): it connects to the forwarded port, feeds telemetry
into the controller and publishes the target in `lane::target_kbps()`.
`src/server/video_qos.rs` treats a non-zero target as an extra ceiling on its
own ratio, so upstream's delay controller keeps running and the old path is
unchanged when no telemetry arrives.

**Phase 2 express lane is now closed end to end, including the tablet UI.**
`tablet_lane` is the tablet listener: it accepts the desktop on 7002, samples
the path RTT from the socket itself (`TCP_INFO`), takes queue delay/drop
counters from the video pipeline, and writes one telemetry ACK per 50 ms. It
starts from `main_init` on Android. `src/client/io_loop.rs` counts
received/evicted frames and stamps the moment a frame enters the video queue;
`src/client.rs` stamps the decode pop, so the ACK reports a measured
enqueue→decode delay. The desktop lane dispatches `ExpressFrame::Input` into
Windows pen/touch/mouse/key injection (`input_dispatch`), and
`tablet_lane::send_input` writes input records back over the same connection.

On the tablet, `choshi_express_input.dart` polls `choshi_tablet_status()` every
500 ms and, while the lane is `connected`, `InputModel` forwards pen samples,
raw multi-touch contacts and absolute hub-mouse records with
`choshi_input_send()`, and skips the upstream `sessionSendMouse` call. The
touch gesture recognizers are disabled for the duration so Windows does not
receive a second, synthesized pointer stream; pinch and canvas pan therefore go
to the desktop as real contacts. Wheel records carry no button mask, so a
scroll during a drag no longer releases the held button. A hardware keyboard on
the USB-C hub is mapped from its USB HID usage to a Windows Set 1 scan code and
sent as `kind=3` records, so typing also bypasses the video queue. Key repeats
are suppressed because Windows autorepeats the injected keydown; media/vendor
keys and the multi-event Pause/Print Screen sequences fall back to the control
channel. The dispatcher remembers held express keys and lifts them when the lane
tears down, so unplugging mid-chord cannot leave Ctrl or Alt stuck down.

**Milestone 3 is implemented.** Rust forwards each Android H.264/H.265 access
unit to a Kotlin `MediaCodec` session, which renders into a `SurfaceTexture` and
a GLES 3.0 CAS/OLED pass owned by a Flutter `SurfaceProducer`; the software
decoder is skipped only after that display's first `eglSwapBuffers`. The tablet
gets a draggable five-slider shader panel with live volatile uniforms. The six
new Kotlin files compile with Android Studio's `kotlinc` 2.3.10. A full Gradle
build is blocked before Kotlin compilation by the project's AGP 8.10.1 versus
the installed Flutter 3.50.1 Gradle plugin; see the Milestone 3 verification
notes.

**Rebranding is now driven by the app name.** `initialize()` sets
`APP_NAME = "ChoshiDesk"` before the custom-client config loads, so upstream's
translation layer substitutes every `RustDesk` brand token at display time and
the fork gets its own config/log directories. Android resources and the desktop
window title are updated separately. **Device testing is still required** for
the touch/pen/keyboard mapping (no tablet on this host).

Note: the last session's final edit had swapped the telemetry frame for a
ping/echo frame in `input_lane.rs` while `lane.rs`/`bitrate.rs` still expected
telemetry, leaving the crate uncompilable. The telemetry frame was restored
(it is what the spec's queue/drop ACK needs) and the crate is green.

The `choshi-core` crate passes 40 tests both in isolation and in the workspace
(`cargo test -p choshi-core`). The root `cargo check --lib` resolves all git
dependencies after the `wezterm` fetch, then stops in `libs/scrap/build.rs`
because `VCPKG_ROOT` is absent (see Build & test).

## Files

### Created
- `crates/choshi-core/Cargo.toml` — crate manifest (`AGPL-3.0`, `windows 0.61` on Windows).
- `crates/choshi-core/src/lib.rs` — `ChoshiError`, `EngineReport`, `engine_report_json()`.
- `crates/choshi-core/src/usb_inspector.rs` — USB hub enumeration + link speed.
- `crates/choshi-core/src/bitrate.rs` — AIMD encoder-target controller fed by the
  50 ms telemetry ACK, capped by the USB link.
- `crates/choshi-core/src/lane.rs` — desktop end of the express socket: reads
  telemetry ACKs, publishes the encoder target, reconnects after a replug.
- `crates/choshi-core/src/tablet_lane.rs` — tablet end (Android): loopback
  listener, `TCP_INFO` RTT, queue/drop feed, one ACK per 50 ms, `send_input`.
- `crates/choshi-core/src/input_dispatch.rs` — packet → pen/touch/mouse/key
  injection, with the live multi-touch contact set and diffed mouse buttons.
- `crates/choshi-core/src/usb_bridge.rs` — `adb forward` dual-lane transport + 500 ms watcher.
- `crates/choshi-core/src/input_lane.rs` — 20-byte express input packet and
  20-byte telemetry frame, kind-dispatching decoder and TCP stream reader.
- `crates/choshi-core/src/stylus.rs` — synthetic pen / touch / HID injection.
- `crates/choshi-core/src/sharp_frame.rs` — `SharpFrameGate`: one idle request
  80 ms after the last express input record.
- `flutter/lib/models/choshi_express_input.dart` — tablet writer for the
  express lane: pen/touch/absolute-mouse/wheel/key records, lane-state polling
  and Flutter-to-wire conversions.
- `CHOSHI_DOCS.md` — this file.

### Modified
- `Cargo.toml` — added `crates/choshi-core` to workspace members and `[dependencies]`.
- `src/flutter_ffi.rs` — eight `choshi_*` FFI entry points; `choshi_adb_start`
  also starts the express lane, `choshi_adb_stop` stops it; `main_init` starts
  the tablet listener on Android. `initialize()` sets the app name to
  `ChoshiDesk` before the custom-client config loads.
- `crates/choshi-core/src/input_lane.rs` — `flags::ABSOLUTE` for hub-mouse
  records that carry a desktop position instead of deltas.
- `crates/choshi-core/src/input_dispatch.rs` — `MouseMove` (absolute) and
  `HWheel` actions; a wheel-only record never diffs the held button mask.
- `crates/choshi-core/src/stylus.rs` — `mouse_move_absolute` (virtual-desktop
  normalised `SendInput`), `wheel_horizontal`, and free
  `mouse_delta`/`mouse_button`/`wheel`/`key` helpers over the shared injector;
  `PartialEq` on the samples.
- `flutter/lib/models/input_model.dart` — forwards pen/touch/mouse/wheel to the
  express lane while it is connected and gates the upstream mouse call.
- `flutter/lib/common/widgets/remote_input.dart` — no synthesized touch
  gestures while the lane is live; releases cancelled contacts.
- `flutter/lib/models/native_model.dart` — starts the lane-state poller after
  `mainInit`.
- `flutter/lib/web/bridge.dart` — hand-written web counterparts (unsupported
  stubs) for the new FFI calls.
- `flutter/lib/common.dart` — `NoSplash.splashFactory` on every Choshi theme.
- `flutter/lib/desktop/widgets/tabbar_widget.dart` — window title token.
- `flutter/android/app/src/main/res/values/strings.xml` — accessibility,
  foreground-service descriptions and the `ChoshiDesk` app label.
- `src/client/io_loop.rs` — Android-only `note_frame`/`note_queued`/
  `note_evicted` calls at the video queue push site.
- `src/client.rs` — Android-only `note_dequeued` at the video queue pop.
- `flutter/android/app/build.gradle` — `applicationId`
  `com.valiantzippu.choshidesk` (namespace stays `com.carriez.flutter_hbb`, so
  the Kotlin/JNI names are untouched).
- `src/server/video_qos.rs` — a live express-lane target caps the ratio; no
  telemetry leaves upstream's controller untouched.
- `flutter/lib/desktop/pages/desktop_home_page.dart` — `澄視 LINK` prototype card + 1 s adb status poll.
- `crates/choshi-core/src/display_lock.rs` — `DisplayAnchors`: published index
  ↔ PnP hardware-ID permutation (device-name fallback), inert until the wired
  link enables it; the virtual display claims slot 0 when it appears.
- `crates/choshi-core/src/lane.rs` — feeds every express input record to the
  sharp-frame gate, resets it on stop/read-loop exit, releases held keys.
- `crates/choshi-core/src/input_dispatch.rs` — tracks express key down/up and
  exposes `release_keys` for lane teardown.
- `src/server/video_service.rs` — anchored capture index in
  `get_capturer_monitor`, sharp request on `WouldBlock`, published `display_idx`
  (not the raw capturer index) passed to `check_display_changed`.
- `src/server/video_service/static_refresh.rs` — `request_sharp_frame` reopens
  the repeat budget only after the source has produced a frame.
- `src/server/display_service.rs` — `anchored_displays` publishes the list in
  the anchored order; identity when anchoring is off.
- `flutter/lib/models/choshi_express_input.dart` — HID usage → Set 1 scan-code
  map, extended-key set and `key()` writer.
- `flutter/lib/models/input_model.dart` — express keyboard branch in
  `handleKeyEvent` (permission-gated, repeat-suppressed, legacy fallback).

## Architecture decisions

- **No AOA.** The wired link is `adb forward` only. `usb_bridge` removes stale
  forwards (`adb forward --remove-all`) and re-adds `tcp:7001` (video/audio)
  and `tcp:7002` (express input) whenever the device disappears and returns.
  MTP and ADB stay usable.
- **Two lanes, two sockets.** Ports are configurable via `AdbBridgeConfig`;
  defaults are 7001/7002. The input socket is expected to set `TCP_NODELAY`
  on the tablet side.
- **Express packet is fixed 20 bytes, little-endian.** `ExpressInputPacket`
  is `#[repr(C, packed)]`; `encode`/`decode` are explicit, no length prefix.
  Bit meanings live in `input_lane::flags` and `input_lane::buttons`. Kind
  `4` (`TELEMETRY_KIND`) is a telemetry frame (`seq`, `rtt_ms`,
  `queue_delay_ms`, `loss_permille`, ten reserved zero bytes); `decode_express`
  dispatches input and telemetry onto `ExpressFrame`, and input kinds stay
  `0-3` so old receivers reject the new frame as unknown. `ExpressFrameReader`
  reassembles a TCP read into frames and drops a corrupt record so its buffer
  stays bounded.
- **USB speed comes from the hub, never an index.** `usb_inspector` enumerates
  `GUID_DEVINTERFACE_USB_HUB` through SetupAPI, then uses
  `IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2` (raw 16-byte payload to
  stay independent of crate bitfield layout) and falls back to `..._EX.Speed`.
  Android OEM vendor IDs are matched (`0x04E8` Samsung first).
- **Bitrate cap.** `UsbLinkSpeed::recommended_bitrate_kbps()`:
  USB 2.0 High-Speed = 22 000 kbps, SuperSpeed(+) = 55 000 kbps,
  Full/Low = 4 000 kbps, unknown = 8 000 kbps.
- **Adaptive bitrate is AIMD with hysteresis.** `bitrate::BitrateController`
  consumes one tablet ACK per `ACK_INTERVAL_MS` (50 ms): a congested sample
  (loss ≥ 2%, queue ≥ 60 ms or RTT ≥ 150 ms) cuts the target by 12.5%; a clean
  sample (loss ≤ 0.5%, queue ≤ 20 ms, RTT ≤ 80 ms) grows the healthy streak,
  and only ten clean ACKs in a row add 1% of the ceiling per ACK. Anything in
  between holds the target and restarts the streak. A session starts at 60% of
  the link recommendation, never drops below `max(ceiling/10, 500)` kbps and
  never exceeds the recommendation, so a USB 2.0 cable cannot be pushed to a
  USB 3.1 rate. `set_limits` clamps immediately when the tablet re-negotiates.
- **The tablet samples, the desktop decides.** `tablet_lane` binds
  `127.0.0.1:7002` before spawning its worker, so a port conflict surfaces from
  `start` and `port: 0` resolves to the bound ephemeral port (used by the
  socket test). It accepts one desktop, sets `TCP_NODELAY`, and every 50 ms
  writes `ExpressTelemetry { seq, rtt_ms, queue_delay_ms, loss_permille }`;
  `seq` wraps. RTT comes from `getsockopt(TCP_INFO)` on the express socket:
  bionic's `libc` does not export `tcp_info`, so the crate declares the
  kernel prefix itself and statically asserts `tcpi_rtt` at offset 68. Drops
  are reported per interval: `note_frame` bumps a received counter and an
  optional dropped counter, the sampler swaps both, so no interval
  double-counts. Queue delay is sticky until replaced. The module only exists
  on Android and under `cfg(test)`; `src/client/io_loop.rs` feeds it behind
  `cfg(target_os = "android")`, so every other build keeps its old path.
- **The desktop owns the lane connection.** `lane` connects to
  `127.0.0.1:<input_port>` (the `adb forward` end), sets `TCP_NODELAY` and a
  250 ms read timeout, and parses reads with `ExpressFrameReader`. Only a
  telemetry ACK moves the target; the input direction belongs to the tablet.
  The target is published in `lane::target_kbps()` (`0` = no lane) and a
  reconnect re-reads the USB speed for a fresh ceiling. A lane that has been
  silent for four ACK intervals republishes `0`, so a stale target cannot keep
  capping the encoder. `choshi_adb_start` starts the lane and
  `choshi_adb_stop` joins it.
- **Windows Ink.** `CreateSyntheticPointerDevice` (not the non-existent
  `InitializeSyntheticPointerDevice` in `windows` 0.61) creates one `PT_PEN`
  and one 10-contact `PT_TOUCH` device. Pen pressure is scaled 4096 → 1024;
  tilt is degrees, clamped to ±90; barrel/eraser map to `penFlags`.
  HID passthrough uses `SendInput` with scancodes and relative mouse deltas.
- **Hub mouse is absolute.** A tablet hub mouse has no acceleration curve to
  reproduce, so the tablet sends `flags::ABSOLUTE` with the desktop position it
  already computed for pen and touch. `stylus::mouse_move_absolute` maps that
  pixel onto the Windows virtual desktop (`MOUSEEVENTF_ABSOLUTE |
  MOUSEEVENTF_VIRTUALDESK`) and button changes are still diffed from the mask.
  A wheel-only record leaves the mask untouched, so scrolling mid-drag cannot
  release the button.
- **The tablet gates its own legacy pointer path.** While `tablet_lane` reports
  `connected`, `InputModel` writes express records and skips
  `sessionSendMouse`; `makeGestures` returns no recognizers so the gesture
  layer cannot synthesize a second pointer stream. Pen samples use Flutter's
  pressure (0..1 → 4096) and tilt (radians → degrees); inverted stylus sets the
  eraser bit, secondary button sets the barrel bit.
- **Monitor identity, not index.** `DisplayAnchors` resolves every
  `scrap::Display::name()` (`\\.\DISPLAYn`) against `display_lock::enumerate()`
  and stores the monitor's PnP hardware ID instead. While `choshi_adb_start` has
  enabled anchoring, `display_service` publishes `all[order[i]]` and
  `get_capturer_monitor` maps the requested published index back to the raw
  enumeration index, so a newly attached HDMI/USB-C display appends instead of
  moving the tablet. The `CHOSHI_VDD_01` panel takes slot 0 the first time it is
  seen, even when it is attached after the link started. A removed monitor
  compacts survivors into the lowest free slots; a Windows device renumber keeps
  each hardware ID in its slot. A monitor whose EDID cannot be read falls back
  to its device name (and a native 2560×1600 geometry is labelled
  `CHOSHI_VDD_01`). `choshi_adb_stop` disables and clears the anchors. With
  anchoring off the permutation is the identity.
- **The idle refinement is server-driven.** `sharp_frame::SharpFrameGate` is
  fed by every `ExpressFrame::Input`; after 80 ms of silence it reports one
  request and rearms only on new input. `video_service` consumes it only in the
  `WouldBlock` arm and calls `StaticRefresh::request_sharp_frame`, which reopens
  the existing repeat budget so the cached pen-up frame is encoded again at
  full quality. No extra capture restart, no per-tick timer, and no request
  before the first encoded frame.
- **Keyboard is HID → Set 1, not platform key codes.** Flutter's hardware key
  event carries `usbHidUsage` (page `0x0007`); the tablet maps the low 16 bits
  to a Windows Set 1 scan code and flags extended keys, then `stylus::key` sends
  `KEYEVENTF_SCANCODE` through `SendInput`. The Windows layout therefore decides
  the character, exactly like a locally attached keyboard. Platform key-code
  media keys fall through to the legacy control channel, and `InputDispatch`
  tracks down keys so a lane drop releases them.
- **Rebrand via APP_NAME.** `initialize()` sets `APP_NAME` to `ChoshiDesk`
  before `load_custom_client`, so `lang::translate` substitutes the brand token
  in every translation and the fork owns its config/log paths. A signed custom
  client config still overrides it. Non-string identifiers (`RustDeskTerminal`,
  `isRustDeskIdd`, the `rustdesk` crate name) are intentionally untouched.
- **Platform stubs.** Everything non-Windows returns `ChoshiError::Unsupported`;
  the crate still compiles for Android/Linux/macOS.

## Build & test

Verified host toolchain (this machine):

```powershell
$env:PATH = "C:\Users\Admin\.cargo\bin;G:\Bunker\Admin\Kawaru\Development\Softwares\flutter\bin;C:\Program Files\LLVM\bin;$env:PATH"
$env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
```

Rust stable MSVC (`cargo 1.99.0`) uses the default `C:\Users\Admin\.rustup` /
`.cargo`; Flutter 3.50.1 / Dart 3.14.0 is under
`...\Softwares\flutter\bin`; LLVM/`libclang.dll` is installed at
`C:\Program Files\LLVM\bin`.

`cargo test -p choshi-core` runs in the workspace and passes 40 tests: 30
baseline, 3 sharp-frame gate tests and 7 display-anchor tests. An isolated copy
is still useful when the workspace resolver is unavailable:

```powershell
$dst = "$env:TEMP\choshi-core-test"
New-Item -ItemType Directory -Force "$dst" | Out-Null
Copy-Item crates\choshi-core\Cargo.toml "$dst\Cargo.toml" -Force
Remove-Item "$dst\src" -Recurse -Force -ErrorAction SilentlyContinue
Copy-Item crates\choshi-core\src "$dst\src" -Recurse -Force
cargo test --manifest-path "$dst\Cargo.toml"   # 40 tests
```

Root crate (slow, needs the full Windows dep set):

```powershell
cargo check --lib
```

**Known environment limit:** the wezterm checkout is now cached, but
`libs/scrap/build.rs` calls `find_package("libyuv")` and panics with
`Couldn't find VCPKG_ROOT` when no vcpkg tree is installed. Install vcpkg,
bootstrap it, and point `VCPKG_ROOT` at it (the manifest requires aom,
libjpeg-turbo, opus, libvpx, libyuv, mfx-dispatch and ffmpeg for
`x64-windows-static` plus host builds) before re-running the root check. This is
an environment dependency, not a ChoshiDesk code failure.

Flutter/Dart are installed, but `flutter analyze` cannot resolve the native
`bind` API because `flutter/lib/generated_bridge.dart` is gitignored and
produced by CI codegen from `src/flutter_ffi.rs`; codegen is not run locally.
The Dart card calls:

```
bind.choshiEngineReport() / choshiUsbInspect() / choshiAdbStart(videoPort:, inputPort:, serial:)
bind.choshiAdbStop() / choshiAdbStatus() / choshiPenTest(x:, y:, pressure:, tiltX:, tiltY:)
bind.choshiTabletStatus()
bind.choshiInputSend(kind:, flags:, pointerId:, buttons:, x:, y:, pressure:,
    tiltX:, tiltY:, deltaX:, deltaY:, scanCode:, timestampMs:)
```

The JSON shapes both sides agree on:

- `usb_inspector::inspect_json()` → `{supported, devices[], android|null, note}`;
  `devices[]` items carry `vendor_id`, `product_id`, `hub_path`, `port`,
  `speed` (`low|full|high|super_speed|super_speed_plus|unknown`), `is_android`.
- `usb_bridge::*_json()` → `{state, serial, adb_path, video_port, input_port,
  forwards[], reconnect_count, last_error}` with `state` in
  `stopped|waiting_for_device|forwarded|error`.

## Logging discipline

The 500 ms watcher and the retry loop must not emit `debug`+ on every tick.
`set_error` logs only the first failure of a run (state transition), and a
forward re-install logs `info` on a real (re)attach but `trace` when it is only
repairing a stale forward.

## Website (`website/`)

Static site forked from the Kaiteyo site's design language and rebranded for
ChoshiDesk. It reuses the Kaiteyo token/theme/prose/slide layers but drops the
CMS, wiki, guides, changelog, shortcuts, screenshots, gallery and docs
pipeline; content lives in `website/content/`.

```powershell
cd website
python build.py          # -> website/dist
```

Pages: landing (10 slides), download, install, roadmap, about, credits,
license, privacy, Q&A, docs hub + 15 docs in 6 sections. The builder also
emits `sitemap.xml`, `robots.txt`, error pages, favicons and `og-cover.svg`,
and rewrites canonical/OG URLs against `site.url` (which already includes
`/ChoshiDesk`).

- **Type.** Chiru (`assets/fonts/chirufont.ttf`, family `Chiru`) is the single
  identity face for Latin, kana and kanji. The file ships empty 1em
  placeholder glyphs for `· – — − ◐ ✓`; `tokens.css` splits the face with
  `unicode-range` and points those marks at a local system face. Re-check any
  new non-ASCII mark against these ranges.
- **Theme.** Four monochrome palettes in `themes.css` + `config/themes.json`:
  OLED (`#000000`/`#0A0A0A`/`#222222`), Gray, Light, Sepia
  (`#F4ECD8`/`#E9DEC4`/`#2C241B`). No Material, no brand colours beyond ink.
- **Landing.** Hero is a grid: desk diorama left, copy right, marquee across
  the foot; art hidden ≤1024 px. Section headers are title-left/lead-right.
  The app-frame mockup uses three ink opacities, not macOS traffic lights.
- **Cards.** Download platform cards carry the shared `.card` base (surface,
  border, radius) plus `.platform-card`; inside `.prose` their copy is
  left-aligned so a feature list reads as a list, not a centred poster.
- **Preview.** `dist` uses `/ChoshiDesk/...` asset paths, so serve the parent
  of a `ChoshiDesk` junction to `dist` (e.g. `python -m http.server 8010`)
  rather than opening files directly. Do not use `build.py --serve`: it
  chdirs into `dist` and locks it on Windows.

Known limits: headless Edge clamps the viewport to ~497 CSS px, so narrower
mobile screenshots are crops, not overflow; the docs sidebar ellipsizes long
headings instead of widening past the 300 px rail.

## App theme layer

The website tokens now exist in Dart. `flutter/lib/common/choshi_theme.dart`
holds the four monochrome palettes (`oled`, `gray`, `light`, `sepia`) as a
`ChoshiPalette` theme extension, plus the `ChoshiThemeMode` enum, its stored
ids (`oled|gray|light|sepia`, matching `data-base-mode`) and the display names
from `config/themes.json` (`Black`, `Gray`, `Light`, `Sepia`). Read the active
palette with `ChoshiPalette.of(context)` in new UI; the USB/ADB link board
already does for its border, ink and muted colours.

`MyTheme.themeFor(mode)` derives a Material theme per palette from the legacy
light/dark base: paper (`scaffoldBackgroundColor`, `canvas`, `card`, dialogs),
ink (`textTheme`, icons, hint), borders, inputs, popup/menu surfaces, buttons
and progress all take palette values, and the `ColorScheme` carries the
palette's brightness. `MyTheme.changeChoshiMode` persists the id, broadcasts
it to other windows (`mainChangeTheme(dark: <id>)`) and swaps the running
theme through `Get.changeTheme` without a restart; the child-window handler
resolves the id with `choshiModeFromId`. The desktop and mobile settings
pickers now list the four modes instead of Light / Dark / Follow system.

The old blue identity is gone: `MyTheme.accent`/`accent50`/`accent80`,
`idColor`, `cmIdColor` and `button` are mid-grey, the color schemes and tab
bar no longer use blue, dialog message icons default to the accent, the
terminal modifier keys, OIDC links and the mobile consent buttons use the
palette `primary`, and `me` is ink. Semantic red/green (errors, online,
password strength) are kept. `Light`, `Dark` and the three new labels `Black`,
`Gray`, `Sepia` live in every `src/lang/*.rs` (`it.rs` left empty for its
translator).

Chiru ships as `flutter/assets/chirufont.ttf` (family `Chiru`). Flutter cannot
split a family by unicode range, and Chiru maps `· – — − ◐ ✓ •` to empty 1em
glyphs, so applying it globally would erase those marks from app strings and
from 14 translation files. It is therefore assigned to display/brand text
only (`ChoshiFonts.chiru`); body and labels keep the system face. The same
split is done with CSS `unicode-range` on the website.

Known limit: a legacy `theme=system` install resolves to Black or Light from
the platform brightness at launch (and on a brightness change), without being
rewritten until the user picks a mode. The app changes are inspection-verified
only -- the generated native bridge is absent, so nothing Dart-side has been
analyzed.

## Milestone 3 — Android native decode + GLES shader

`choshi/video` is a new platform channel implemented by `ChoshiVideoPlugin`.
`ChoshiVideoPipeline` starts one `ChoshiVideoSession` per display on the
platform thread, so `TextureRegistry.SurfaceProducer` is never created from
Rust's video thread. `pushFrame` is the JNI entry point: Rust forwards every
encoded access unit as a direct `ByteBuffer`, Kotlin copies it into a bounded
six-frame queue, and the session worker decodes it. Before the first keyframe
the session accepts and drops frames without configuring the codec, so a native
start in the middle of a GOP cannot initialize `MediaCodec` from a P-frame; the
software decoder remains active throughout. Rust keeps its software
decoder running until Kotlin reports that display's first successful
`eglSwapBuffers`; only then does `src/client.rs` skip the CPU path. A display
counts as ready only after the GL swap, not after codec output. Recording
(`record_state && record_permission`) always disables the skip, so the existing
recorder keeps receiving frames.

`ChoshiVideoDecoder` configures `MediaCodec` for `video/avc` or `video/hevc`
with `KEY_LOW_LATENCY=1` on API 30+, `KEY_PRIORITY=0` on API 23+, and
`KEY_ALLOW_FRAME_DROP=1` on API 33+. It retries the tuned format without low
latency and then a plain format. Annex B VPS/SPS/PPS are extracted into
`csd-0..2`; the crop rectangle's output dimensions become the Flutter texture
size. The decoder renders into a `SurfaceTexture` owned by
`ChoshiGlRenderer`.

`ChoshiGlRenderer` owns an EGL/GLES 3.0 context and a dedicated render looper.
It creates the external texture, compiles the CAS/OLED shader and presents
through `eglSwapBuffers` + `SurfaceProducer.scheduleFrame`. The five parameters
come from a volatile `ChoshiShaderParams` read once per draw; changing a slider
never recreates the surface, codec or context. Defaults are sharpness 0.55,
contrast 1.0, black floor 0.02, gamma 1.0 and saturation 1.0; ranges are CAS
0.0..1.0, contrast 0.5..1.5, black floor 0.0..0.15, gamma 0.7..1.4 and
saturation 0.0..1.5. Crop/orientation is handled by
`SurfaceTexture.getTransformMatrix`; the viewport uses the decoded crop size.

`ChoshiShaderModel` (`flutter/lib/models/choshi_shader_model.dart`) owns the
five clamped setters, coalesces slider bursts into one `setParams` message per
microtask, stores `onTextureReady` surfaces by display and removes them on
`onPipelineError`. `_ensureChoshiVideo()` starts the pipeline on the first RGBA
event when the current display and rectangle are known; entering all-displays
mode or a non-default connection stops the native sessions so the software path
resumes. `ImagePaint` places the returned `Texture` at the existing
canvas transform above the `CustomPaint` fallback, and `ChoshiShaderPanel` is a
draggable, collapsible monochrome five-slider overlay that is only shown while
a native surface is active. Start/stop are tied to session reset and close.

A fatal GL or decoder error removes that display's session and surface. The
next `pushFrame` returns false, so Rust resumes software decode on the existing
path; the failed session is not recreated until a new `start`.

Files created:

- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiShaderParams.kt`
- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiGlRenderer.kt`
- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiVideoDecoder.kt`
- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiVideoSession.kt`
- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiVideoPipeline.kt`
- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/choshi/ChoshiVideoPlugin.kt`
- `flutter/lib/models/choshi_shader_model.dart`
- `flutter/lib/mobile/widgets/choshi_shader_panel.dart`
- `src/platform/choshi_video.rs`

Files modified:

- `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/MainActivity.kt`: registers `ChoshiVideoPlugin`.
- `flutter/android/app/src/main/kotlin/ffi.kt`: `setChoshiVideoSink` / `setChoshiVideoReady` native declarations.
- `src/platform/mod.rs`: Android-only `choshi_video` module.
- `src/client.rs`: forwards Android H.264/H.265 frames and skips software decode only when the display is ready and recording is off.
- `flutter/lib/models/model.dart`: creates `choshiShaderModel`, starts it on RGBA events, stops it on reset/close.
- `flutter/lib/mobile/pages/remote_page.dart`: native `Texture` overlay and shader panel.
- `src/lang/template.rs` and `src/lang/*.rs`: appended `Shader`, `Sharpness`, `Contrast`, `Black floor`, `Gamma`, `Saturation` as empty entries (English fallback); `en.rs` is unchanged because the keys are already the display text.

Verification:

- `cargo test -p choshi-core` -> 40 passed, 0 failed.
- `rustfmt --edition 2021 --check src/platform/choshi_video.rs` -> clean.
- The Android-only Rust module was typechecked in an isolated scratch crate with
  `jni 0.21` and stub `base`/`hbb_common` types (`cargo check --offline`) ->
  success, dead-code warnings only, because this host has no Android Rust
  target.
- The six Kotlin files compile with Android Studio's `kotlinc` 2.3.10 against
  `android-36.1/android.jar`, Flutter's engine `flutter.jar`, androidx
  `annotation-jvm-1.9.1.jar`, and a two-method `ffi.FFI` stub -> exit 0, only
  the pre-existing `INFO_OUTPUT_BUFFERS_CHANGED` deprecation warning. The real
  `ffi.kt` also compiles against the Android SDK with a one-line
  `RdClipboardManager` stub, so the two new native declarations are valid.
- `dart format` is clean on the two new Dart files; `dart analyze` on
  `choshi_shader_model.dart` and `choshi_shader_panel.dart` -> no errors, only
  the project-wide `material_ui` deprecation info. `remote_page.dart` -> no
  errors, four pre-existing infos (Material import, `WillPopScope` twice,
  `withOpacity`). `model.dart` still stops at the absent
  `generated_bridge.dart`; every reported error is a missing generated bridge
  symbol, and none touch the new hooks.
- Gradle: Gradle 8.11.1 was downloaded and launched. Project configuration is
  blocked before Kotlin compilation because the installed Flutter 3.50.1
  Gradle plugin requires Gradle >= 9.3.1; bypassing its version check with
  `-PskipDependencyChecks=true` then fails applying the Flutter plugin with
  `NoSuchMethodError:
  com.android.build.api.dsl.ApplicationExtension.getDefaultConfig()` because
  the project pins AGP 8.10.1 while the installed Flutter plugin expects the
  AGP 9 API. Upgrading the project's AGP/Gradle is outside this change, so no
  APK was built. The standalone Kotlin compile above is the code-level proof.

Known limits:

- Android Kotlin/EGL/MediaCodec behaviour is compile- and inspection-verified only until a device test; no tablet is attached.
- `SurfaceProducer.Callback` is not implemented. A background surface loss is recovered by recreating the EGL window surface on the next frame, but an abandoned codec surface becomes a terminal session error and falls back to software until a new `start`.
- After a native failure the software decoder may show artifacts until the next keyframe.
- While native presentation is active, client features that read the Flutter
  RGBA image instead of the texture see the last software frame. Recording is
  the only such path handled explicitly; screenshot/OCR-like consumers are not.
- Recording disables the native skip while active; if the native pipeline was already presenting, the software decoder resumes from the current frames.

## Regression surface

- `src/flutter_ffi.rs::main_init` now also starts the tablet listener on
  Android. Other platforms are untouched (the block is `cfg(target_os =
  "android")`).
- `src/client/io_loop.rs` adds `cfg(target_os = "android")` counter/stamp
  calls next to the existing push/flush branches; `src/client.rs` adds one at
  the decode pop. The queue, refresh, keyframe and discard logic is unchanged,
  and no other platform compiles the calls.
- The desktop lane now injects input packets. On non-Windows hosts injection
  returns `Unsupported` and is logged once; telemetry still flows.
- `InputModel` behaviour changes only while the express lane is `connected`:
  the same pointer events take the express path instead of
  `sessionSendMouse`, and touch gestures are suspended. The keyboard branch
  additionally requires `keyboardPerm` and a standard USB HID usage; unmapped
  media keys, Pause and Print Screen continue into the existing map/legacy path.
  Repeats are consumed only for keys that would have been forwarded. With no
  desktop connected every branch is byte-for-byte the previous behaviour.
- Monitor anchoring is Windows-only and inert until `choshi_adb_start` enables
  it; `choshi_adb_stop` disables and clears it. `update_sync_displays` now
  iterates the anchored permutation, which is the identity when off;
  `get_capturer_monitor` adds a Windows-only published→raw remap and logs only
  when the index changes. Both call sites resolve capture names to PnP hardware
  IDs through one `EnumDisplayDevicesW` pass; when the ID is missing the device
  name is used. `check_display_changed` now receives the service's
  published `display_idx`, matching the index space of `SYNC_DISPLAYS` (the old
  code passed the raw capturer index, which differed only under anchoring).
- The sharp-frame hook is Windows-only and runs only in the `WouldBlock` arm;
  the gate has no input until an express record arrives, so sessions without
  the wired link never request. `request_sharp_frame` no-ops before the first
  encoded frame. No Dart timer or capture restart was added.
- `input_dispatch` adds a set of held keys; telemetry and pointer handling are
  untouched. `lane` calls `release_keys` at read-loop exit alongside the
  existing `stylus::release_all`.
- `initialize()` now sets `APP_NAME` to `ChoshiDesk`. This also moves the
  config/log/data directories and the URI prefix (`choshidesk://`); a signed
  custom client config still wins. Existing RustDesk installs do not share
  their config with this build.
- `src/client.rs` now forwards Android H.264/H.265 encoded frames through a
  display-keyed JNI sink and skips its software decoder only when that exact
  display has presented a native GL frame and recording is inactive. The hook
  is `cfg(target_os = "android")`; every other platform and every non-ready
  display executes the existing software path unchanged. If the JNI call fails,
  the hook returns false and decoding continues exactly as before.
- `src/platform/mod.rs` exposes the new module only on Android.
- `ffi.kt` adds two native declarations; no existing declarations changed.
- `MainActivity` registers the new plugin in addition to the existing engine
  configuration; if plugin registration fails, the Flutter side treats the
  channel as missing and stays on software decode.
- `ImagePaint` returns the original `CustomPaint` directly whenever no native
  surface is active, and its `Stack`/`Texture` path only runs after a surface
  arrives. The shader panel is inserted in the mobile paints list but returns a
  `SizedBox.shrink()` while no surface is active, so it cannot intercept input
  on the software path.
- `ChoshiShaderModel` is created for every `FFI` instance but `start()` is
  Android-only and only runs while `connType == defaultConn` and a concrete
  display rectangle is known. If the connection becomes a non-default type or
  the display mode becomes all-displays, the model stops the native pipeline
  before returning to the software path; all-displays mode never presents a
  native texture.
- `src/lang/*.rs` gains six empty keys from this change; every existing key and
  translation is byte-for-byte unchanged, and `en.rs` is untouched. The
  `Black`/`Gray`/`Sepia` entries in the same working-tree diff belong to the
  theme work, not this milestone.
- `crates/choshi-core` is new/changed only as described above; upstream files
  are otherwise untouched.

## Milestone 4 — rebrand, suite UI, website and docs

**Brand is user-facing ChoshiDesk, internal identifiers stay.** `initialize()`
still sets `APP_NAME = "ChoshiDesk"`, so every translation and every
`get_app_name()` surface renders the new name. The explicit sweep covered the
Windows runner metadata and fallback title, Android `app_name`/accessibility
strings, launcher and notification icons, the MSI preprocessing defaults and
its localized package strings, the Linux desktop entries (with both
`rustdesk://` and `choshidesk://` accepted), the About/Privacy/Website links on
desktop and mobile, the update card, the install EULA, the public-server guide,
the TOTP issuer and the Windows message-box caption. User-facing URLs now come
from `flutter/lib/common/choshi_links.dart`. The About card's old blue
copyright panel is a bordered monochrome card with the brush mark, and the
remote pointer trace/tap colour is grey instead of blue. The `rustdesk` crate/lib name,
`RustDeskIddDriver`, the `ffi` package and the JNI exports are untouched, and
the AGPL notices remain in `LICENCE` and the website Credits/License pages.

**Brush mark and full icon set.** `res/generate_choshi_brand.py` uses Yuji
Syuku (SIL OFL) outlines to build a wide `澄視` lockup, a vertical seal, and
black/white variants. It writes `res/choshi_logo*.svg`, `choshi_mark*.svg`,
`choshi_app_icon.svg`, 16–1024 px `app_icon_*.png`, `res/icon.ico`,
`res/tray-icon.ico`, the Flutter `choshi_*.svg` / `logo*.png` / `icon.png`
assets, the Windows runner icon, every Android mipmap (launcher, round,
adaptive foreground, notification) and the website brush logo/favicons. The
repository's global `*png` / `*svg` ignore rules are narrowed with explicit
negations for those shipped brand files.

**Suite UI.** `choshi_theme.dart` is the only palette source (Black, Gray,
Light, Sepia); `themeFor` carries the palette extension, monochrome
`ColorScheme` and `NoSplash` for every platform. `choshi_suite.dart` provides
the flat primitives. Desktop `desktop_home_page.dart` now has the 60 px rail,
the collapsible 286 px sidebar and the `澄視 LINK` command card: live USB link
badge, express target, hardware-ID panel state, wired/Wi-Fi segments, Start/Stop
ADB, rescan, pen test, relock and the three 16:10 presets. Polling is split
across the existing 500 ms tick. The card calls the new `choshi_lane_status`,
`choshi_display_monitors`, `choshi_display_lock` and
`choshi_display_set_resolution` FFI entries. Android now uses
`ChoshiMobileRail`, the `澄視 SECOND SCREEN` hero (USB/Wi-Fi, 16:10 telemetry),
the monochrome remote-ID field and the draggable, auto-collapsing control pill
(five shader sliders, Pen/Touch, Virtual/Hub keyboard, toolbar, disconnect). The
session gesture bar is a flat container instead of a `BottomAppBar`, and the
session/file-manager popups no longer draw an elevation shadow.

**Website.** The site is fully ChoshiDesk-branded: site metadata, roadmap
statuses (Phases 2–4 now reflect the shipped display lock, telemetry/bitrate
and identity work), marketing copy, the AGPL note and all product links. A new
`docs/display/shader.md` documents the GLES CAS/OLED pass, and the landing
Display chapter gained a shader card plus the Tab S5e native-mode note.
`python build.py` renders 31 pages (16 docs, 8 Q&A) and a link check over 2152
local `href`/`src` targets found 0 missing files.

**Master docs.** `README.md` was rewritten around the wired second-screen
product, with the ASCII data path, quick start for USB and Wi-Fi, the directory
map, build commands and licence notes. `ARCHITECTURE.md` is new and walks the
dual-lane protocol, every `choshi-core` module, the input/display/decode paths,
the four-palette UI layer, the website pipeline and a task→file index.

**Milestone 4 files (main).**

- `res/generate_choshi_brand.py`; `res/choshi_*`, `res/app_icon_*`,
  `res/icon.ico`, `res/tray-icon.ico`.
- `flutter/assets/chirufont.ttf`, `flutter/assets/choshi_*.svg`,
  `flutter/assets/logo*.png`, `flutter/assets/icon.png`.
- `flutter/lib/common/choshi_theme.dart`, `choshi_links.dart`,
  `widgets/choshi_suite.dart`.
- `flutter/lib/desktop/pages/desktop_home_page.dart`,
  `flutter/lib/mobile/pages/{home,connection,remote,server,settings}_page.dart`,
  `flutter/lib/mobile/widgets/choshi_shader_panel.dart`.
- `flutter/windows/runner/{Runner.rc,main.cpp,resources/app_icon.ico}`;
  Android `strings.xml`, manifest, colors, launch backgrounds and mipmaps.
- `res/msi/preprocess.py`, `res/msi/Package/Language/Package.en-us.wxl`;
  `res/rustdesk.desktop`, `res/rustdesk-link.desktop`.
- `src/flutter_ffi.rs` (lane/display entries only), `src/auth_2fa.rs`,
  `src/platform/windows.rs` (display name only).
- `README.md`, `ARCHITECTURE.md`, `website/`.

**Verification.** `cargo test -p choshi-core` → 40 passed; `cargo check -p
choshi-core` → clean. `rustfmt --check src/auth_2fa.rs` → clean. `dart format`
was run on every touched Dart file; `dart analyze` over the ChoshiDesk UI files
reports only the project-wide `material_ui` deprecation info and two legacy
unused-element warnings in `desktop_setting_page.dart`. The
remaining analyzer errors are not from this milestone: `common.dart` has four
`DialogTheme`/`TabBarTheme` vs `DialogThemeData`/`TabBarThemeData` errors and
one nullable assignment under Flutter 3.50.1, and `model.dart`/`native_model.dart`
stop at the absent, CI-generated `generated_bridge.dart`. Android Gradle is
still blocked by the AGP/Flutter-plugin mismatch recorded below.

**Remaining real-device checklist.** Plug the S5e in, confirm the USB badge
reports High/SuperSpeed, start ADB, verify `CHOSHI_VDD_01` locks and the
presets change modes, then check pen pressure/tilt, three-finger touch, hub
keyboard and mouse (including unplug mid-chord), the five shader sliders, the
pill's drag/auto-collapse, all four themes, and the Wi-Fi fallback. No tablet
is attached to this host, so all of that is still inspection-verified.

## Milestone 5 — CI for `ValiantZippu/ChoshiDesk`

**Symptom.** Every `flutter-ci` / `flutter-nightly` / `flutter-tag` run failed at
startup with *"the nested job 'generate-sbom' / 'publish-signed-update-metadata'
is requesting 'contents: write', but is only allowed 'contents: read'"*. A
reusable workflow can never be granted more than its caller, and the three
`flutter-*.yml` callers declared no `permissions:` block at all.

**Permission fix.** Each caller now grants `contents: write` on the job that
calls `flutter-build.yml` (`flutter-ci.yml`, `flutter-nightly.yml`,
`flutter-tag.yml`). `flutter-tag.yml` still passes
`publish-update-metadata: ${{ github.repository == 'rustdesk/rustdesk' }}`, so the
signing path stays off on the fork.

**Upstream-only job guards.** `flutter-build.yml` now skips the jobs that need
upstream infrastructure or keys on any other repository, with
`github.repository == 'rustdesk/rustdesk'` folded into their existing `if:`:
`generate-sbom`, `publish_unsigned`, `build-rustdesk-ios`, `build-for-macOS`,
`build-rustdesk-linux`, `build-rustdesk-linux-riscv64`,
`build-rustdesk-linux-sciter`, `build-appimage` and `build-flatpak`.
`publish-signed-update-metadata` already had the guard. Fork runs therefore build
only Windows and Android (and skip the SBOM/macOS/Linux/RISC-V hours entirely);
Android signing was already conditional on `secrets.ANDROID_SIGNING_KEY`, so it
falls through to the unsigned APK path. All reusable-workflow references are
local (`./.github/workflows/...`), so nothing points at `rustdesk/rustdesk`.

**New `.github/workflows/build-choshi.yml`.** Triggered by `workflow_dispatch`
and `push` on `master`, `permissions: contents: read`, with four jobs:

| Job | Runner | Output |
|---|---|---|
| `engine-tests` | `windows-latest` | `cargo test -p choshi-core --locked` |
| `bridge` | `ubuntu-22.04` | `cargo-expand 1.0.95` + `flutter_rust_bridge_codegen 1.80.1` (matching `flutter_rust_bridge = "=1.80"`), uploads `choshi-bridge` (`generated_bridge.dart`, `bridge_generated.rs`, `.io.rs`, `.freezed.dart`, both C headers) |
| `android-arm64` | `ubuntu-latest` | Java 17, NDK `r28c`, `cargo-ndk 3.1.2`, vcpkg `arm64-android` deps, `flutter/ndk_arm64.sh`, `flutter build apk --release --target-platform android-arm64` → `ChoshiDesk-android-arm64` |
| `windows-x64` | `windows-2022` | LLVM 15.0.6, vcpkg `x64-windows-static`, `python build.py --portable --flutter --skip-portable-pack --hwcodec --vram` → `ChoshiDesk-windows-x64` (the `flutter/build/windows/x64/runner/Release` tree) |

Both build jobs consume the `choshi-bridge` artifact, so a clean checkout does
not need committed bridge files. Flutter is pinned to 3.24.5 and Rust to 1.75 to
match `flutter-build.yml` and `flutter/pubspec.lock`. The Android job swaps
`signingConfigs.release` for `signingConfigs.debug` exactly as upstream does, so
the APK is installable without a fork keystore.

**Artifacts.** Download them from the run page (Actions → Build ChoshiDesk →
run → Artifacts). `ChoshiDesk-android-arm64` is a single `ChoshiDesk-android-arm64.apk`
(`adb install`-able on the S5e); `ChoshiDesk-windows-x64` is the runner release
directory containing `rustdesk.exe` and its DLLs — run it in place, do not copy
the exe out of the tree.

**Validation.** `python -c "import yaml,glob; ..."` with `yaml.safe_load` over all
13 files in `.github/workflows/` parses clean (4 jobs in `build-choshi.yml`, 18 in
`flutter-build.yml`). GitHub-side startup validation was not run here: the
permission grant matches the documented caller/callee rule, and every guarded
job is still reachable on `rustdesk/rustdesk`.

## Milestone 6 — green CI and date-stamped releases

**The first pipeline failures.** `Build ChoshiDesk #1` (run `47462801647`)
passed the `choshi-core` job (40/40) and then died in `generated_bridge.dart` at
*Install flutter rust bridge deps*: `flutter pub get --enforce-lockfile` exited
65 with *Unable to satisfy `pubspec.yaml` using `pubspec.lock`*. The committed
lock had been resolved by Flutter 3.50.1, while every build job pins Flutter
3.24.5; the resolver wanted 17 changes, including the SDK-pinned
`characters 1.3.0`, `collection 1.18.0`, `meta 1.15.0` and `clock 1.1.1`.
Android and Windows were skipped.

`Full Flutter CI #2` (run `47462801673`) failed in both retired bridge matrix
entries: the 3.22.3 entry could not apply
`flutter_3.22_bridge_pubspec.lock.diff`, and the 3.44.9 entry could not apply
`apply_flutter_3.44_source_patches.sh`, because both patches still expect the
old lock. The i686 Windows job also failed; the x64 and ARM64
`build-RustDeskTempTopMostWindow` jobs passed. All upstream-only workflow files
now live in `.github/workflows/upstream/`, which GitHub does not discover.
`ci.yml` remains at the top level (renamed **ChoshiDesk Core CI**) for the Rust
workspace tests; `build-choshi.yml` is the only Flutter/desktop/android
pipeline that runs.

**Lockfile repair.** `flutter/pubspec.lock` is now the Flutter 3.24.5
resolution: `sdks: dart >=3.5.0 <4.0.0`, `flutter >=3.24.0`,
`flutter_rust_bridge 1.80.1`, `freezed 2.5.7`, `analyzer 6.7.0`, and the SDK
pins above. That is the file `flutter pub get --enforce-lockfile` is verified
against in all three build jobs.

**Release pipeline.** `.github/workflows/build-choshi.yml` is now **ChoshiDesk
Build & Release**. It still runs on every push to `master`, and adds
`workflow_dispatch` inputs (`release_tag`, `create_release`) plus tag pushes
matching `*-release-v*`. The `release` job needs the bridge, APK and Windows
jobs, receives `contents: write`, validates the tag with
`^[0-9]{4}\.[0-9]{2}\.[0-9]{2}-release-v[0-9]+\.[0-9]+\.[0-9]+$`, and uses
`softprops/action-gh-release@v2` to publish:

- `ChoshiDesk-windows-x64-portable.zip` — the portable Windows x64 tree,
- `ChoshiDesk-android-arm64.apk` — the arm64-v8a APK,
- `choshi-generated-bridge.zip` — the generated bridge for this build.

Release notes list the 2560×1600 16:10 `CHOSHI_VDD_01` EDID, the dual
USB 2.0/3.1 lanes, Windows Ink 4096 pressure/±90° tilt, and the GLES 3.0
CAS/OLED shader. The first tag is `2026.12.05-release-v0.1.0`; the convention is
`YYYY.MM.DD-release-vX.Y.Z`. Tag pushes build the same commit again and publish
the release only when all three jobs are green.

**Build hardening.** The workflow pins Rust 1.75 with the same
`dtolnay/rust-toolchain` commit as upstream (the engine, bridge, Android and
Windows jobs all use it), keeps Flutter 3.24.5, verifies the custom Windows
engine zip's SHA-256 (`ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e`),
and packages the runner tree itself instead of uploading a loose folder.
`crates/choshi-core/src/usb_inspector.rs` now reads the packed
`SP_DEVICE_INTERFACE_DETAIL_DATA_W::DevicePath` through `std::ptr::addr_of!`
instead of forming a reference to it; this is required by current rustc and
remains valid on the 1.75 build pin. `README.md` was upgraded to the suite's
badge/feature-matrix layout with the same Downloads table and licence/upstream
attribution as Kaiteyo.

**Getting to green.** Four defects stayed hidden until the first rerun:
`generated_bridge.dart` needed the Rust toolchain's `rustfmt` component; the
bridge packaging copied the macOS and iOS `bridge_generated.h` into the same
directory, so they now go to `macos/` and `ios/` subdirectories; the LLVM
installer received `runner.arch` (`X64`) and now receives `arch: x64`; and the
cached Flutter SDK kept the 3.24.5 dropdown patch between runs, so the patch
step runs `git checkout -- .../dropdown_menu.dart` before `git apply`. Android
then needed three more fixes: `gcc-multilib`, `g++-multilib` and `libc6-dev`
for `hwcodec`'s 32-bit headers; `BINDGEN_EXTRA_CLANG_ARGS` pointing at the
NDK r28 sysroot so `kcp-sys` stops reading `/usr/include/bits/floatn.h`; and
`memoffset::offset_of!` in `choshi-core`, because `std::mem::offset_of!` is
still unstable on the pinned Rust 1.75.

**Verification.** The green master run is `ChoshiDesk Build & Release`
`47493803645` (commit `f4952df6c`): `generated_bridge.dart`, `Windows x64
release` and `Android release APK (arm64-v8a)` all **success**; `Publish GitHub
Release` is skipped on `master` by design. `ChoshiDesk Core CI` `47493803743`
also passed. The artifacts are real: the APK is 32,773,655 bytes and its
`lib/arm64-v8a/librustdesk.so` is `ELF64 little-endian AArch64`; the Windows
zip is 36,744,661 bytes with `rustdesk.exe`, `librustdesk.dll` and every
Flutter/plugin DLL; the bridge zip is 83,224 bytes and keeps the macOS and iOS
headers apart. `cargo test -p choshi-core --locked` → 40 passed on this
Windows host, and `cargo check -p choshi-core --target
x86_64-unknown-linux-gnu` passed before the Rust 1.75 Android compile in CI.
The engine zip hash was checked with `certutil`
(`ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e`) and
matches the workflow. `python` + `yaml.safe_load` parses both top-level
workflow files; `git diff --check` is clean. Local Flutter analysis remains
limited to the errors recorded in Milestone 4 because the bridge artifact is
produced by CI.

**Published release.** Tag run `ChoshiDesk Build & Release` `47499517801`
rebuilt commit `39eefe7ed` and completed all five jobs, including `Publish
GitHub Release`. The release is
<https://github.com/ValiantZippu/ChoshiDesk/releases/tag/2026.12.05-release-v0.1.0>
(non-draft, non-prerelease) with `ChoshiDesk-windows-x64-portable.zip`
(36,744,656 bytes), `ChoshiDesk-android-arm64.apk` (32,773,606 bytes) and
`choshi-generated-bridge.zip` (83,224 bytes). The downloaded APK's
`lib/arm64-v8a/librustdesk.so` is `ELF64 little-endian AArch64`.

## Milestone 7 — v0.2 in progress (uncommitted)

Work in the tree at the time of this audit. Nothing here is committed or in a
release; the v0.1.0 tag and its assets are untouched.

### Typography and theme

- `ChoshiFonts` no longer exposes `chiru`; the app ships one sans face
  (`Segoe UI` with `Inter`/`Roboto` fallbacks) and a mono face for telemetry.
  `Chiru` was removed from `flutter/pubspec.yaml` fonts.
- `MyTheme` applies `ChoshiFonts.ui` to `textTheme` and `primaryTextTheme`.
- `ChoshiBrandLockup` / `ChoshiSectionLabel` lost the wide letter-spacing and
  now read as normal sans headings.

### Desktop shell

- `flutter/lib/desktop/choshi/choshi_desktop_shell.dart` (new, ~122 KB) is a
  self-contained shell: 64 px rail, 252 px sidebar, Ctrl+K palette, Home /
  Displays / Pen / Setup / Remote / Settings canvases, a read-only screen
  layout map, and a pen test pad.
- `desktop_home_page.dart` renders it for non-incoming sessions and keeps
  `buildRightPane` behind the Remote section, so the upstream connection page
  is untouched. Incoming-only sessions keep the old layout.
- Two callbacks the shell referenced (`_choshiInstallDisplay`, `_choshiPenAt`)
  were missing and are now implemented.

### Engine hooks

- `virtual_display_manager::install_driver_for_setup()` installs the bundled
  driver without plugging a monitor; `is_driver_installed()` reports driver
  presence for the setup checklist.
- `choshi_display_monitors()` appends `driver_installed` to the payload.
- `choshi_virtual_display_install()` is the new setup-checklist entry point and
  is stubbed on the web bridge.

### Brand purge (v0.2 slice B)

- The Windows runner is `ChoshiDesk.exe`: `BINARY_NAME` in
  `flutter/windows/CMakeLists.txt`, `InternalName`/`OriginalFilename` in
  `Runner.rc`, the portable-packer entry point in `build.py`, and the CI
  artifact check and release note in `build-choshi.yml` all agree.
- Localized product names need no per-language edit: `src/lang.rs` already
  rewrites the `RustDesk` token in every translation value with
  `get_app_name()`, which is `ChoshiDesk` (set in `flutter_ffi.rs`). The
  language files stay upstream, so translation updates merge cleanly.
- `README.md` names `ChoshiDesk.exe`; the website declares version 0.2.0.
- Removed the two surviving jargon strings from the shell (ADB forwarding,
  hardcoded 2560 x 1600).
- Left internal on purpose: crate/`librustdesk.so`/JNI/driver symbols,
  `RustDeskIddDriver`, the MSI/WiX installer sources and the Linux package
  metadata, none of which ship in the Windows portable/APK artifacts.

### Multi-device engine model (v0.2 slice C1/C2)

- `crates/choshi-core/src/session.rs`: `SessionRegistry` gives each Android
  serial a display slot (0-3) and the forwarded pair that belongs to it
  (`7001/7002`, `7003/7004`, ...). Claims are idempotent, release frees the
  slot, and a fifth device is refused. Exposed to Dart as
  `choshi_session_claim` / `choshi_session_release` / `choshi_sessions`, with
  web stubs.
- `crates/choshi-core/src/panel.rs`: `PanelMetrics` parses the width, height,
  density, rotation and fold state a device reports, swaps them for 90/270,
  and produces the `PanelMode` the Windows display should adopt. Named ratios
  (`16:10`, `20:9`, ...) are recognised. Exposed as `choshi_panel_mode`.
- `ChoshiError::InvalidPanel` carries bad metrics instead of a generic error.
- Engine tests are now 51 (11 new): port/slot allocation and reuse, the
  four-device cap, idempotent re-claim, rotation swap, and aspect recognition
  for 16:10, 16:9, 20:9, 4:3 and both orientations.
- Still unwired: `usb_bridge`, `lane` and `tablet_lane` keep their process
  globals; the APK does not send metrics yet; the Flutter sidebar still shows
  one tablet. Those are the remaining C1 integration, C2 Android reporter and
  C3/C4 steps.

### Known gaps in this state

- `cargo test -p choshi-core` passes (40 tests). Rust `src/` changes and the
  Flutter UI are inspection-only: `cargo check --lib` needs `VCPKG_ROOT` and
  `flutter analyze` needs the generated bridge.
- The shell is still single-device even though the registry exists:
  `usb_bridge`, `lane` and `tablet_lane` keep process-global state and the link
  start still uses the fixed `7001/7002` pair, so the engine has the model but
  no per-device start path yet.
- The tablet never reports its native resolution, DPI or rotation yet, so
  `panel::PanelMetrics` has no producer on the Android side.
- Branding: the Windows binary, README, release notes and shell copy are
  ChoshiDesk; the MSI/WiX sources and Linux packaging still carry the upstream
  name because they are not part of the shipped artifacts.
- No reverse-engineering artifacts exist; `reference/REPORT/` has not been
  created (the reference binaries live in the sibling `..\reference`).

## Slice C completion (2026-12-06)

Slice C is implemented on `master` and verified by CI at `5c644a192`:

- `acb8c4df6` `feat(core): wire SessionRegistry into usb_bridge and lanes`
- `e9b73f8b4` `feat(core): per-device virtual display targeting`
- `ba95f69c6` `feat(android): report panel metrics and rotation at link start`
- `5c644a192` `feat(desktop): bind shell sidebar to SessionRegistry`

### Per-device transport and ports

- `usb_bridge`, `lane` and `tablet_lane` now key every transport by ADB
  serial. `choshi_adb_start(serial)` claims the device first and then installs
  that claim's forwards; an empty serial resolves the first authorised device
  for compatibility with the single-tablet flow.
- A claim owns `video_port = 7001 + 2 * slot` and
  `input_port = 7002 + 2 * slot`, so slots 0-3 map to
  `7001/7002`, `7003/7004`, `7005/7006` and `7007/7008`. Claims are idempotent;
  re-claiming a connected serial returns its existing pair.
- `choshi_adb_stop(serial)` stops that lane and bridge, releases the claim and
  frees the slot/pair for the next device. An empty serial stops all lanes and
  clears the registry. Display anchoring is disabled only when the last claim
  is gone.
- `choshi_sessions` exposes the live claim list for the sidebar; the tablet's
  own lane still uses the local key when no serial is supplied.

### Panel reporting

- `input_lane` adds `PANEL_KIND = 5`, a validated 20-byte `ExpressPanel` record
  carrying natural width/height (`u16`), density (`u16`), rotation (degrees),
  foldable flag and fold state. `decode_express` now dispatches input,
  telemetry and panel frames.
- `lane` feeds a panel frame into `session::set_panel` for the lane's serial, so
  `display_lock::monitors_json` publishes the device's real mode and presets.
- `tablet_lane` keeps the last panel report and writes it before the first
  telemetry ACK on every connection. A report that reaches Rust before
  `main_init` starts the lane is held in `PENDING_PANEL` until the lane exists.
  Rotation or fold changes overwrite the stored report and are sent
  immediately when the desktop is attached.
- Android `ChoshiPanelReporter` reads the natural display mode, rotation,
  density and hinge sensor, registers a `DisplayManager` listener and reports
  through `FFI.choshiPanelMetrics(json)`. `MainActivity` starts it on resume,
  stops it on pause and re-reports on configuration changes.

### Desktop shell binding

- `ChoshiDeviceSession` / `ChoshiPanelMetrics` parse the registry payload into
  typed Dart models.
- The shell sidebar renders one row per claimed device with its serial, slot
  and reported panel label; selecting a row changes the active device.
- The desktop polls `choshi_sessions`, defaults the selection to the first
  claim, and resolves display target/presets from that serial's entry in
  `monitors_json`. The selected serial is passed through the preset and custom
  size callbacks, and start/stop act on the selected device. No guided setup
  flow was added.

### Verification

- `cargo test -p choshi-core --offline`: 60 passed, 0 failed.
- `dart analyze` on the three modified shell files: 0 errors, 0 warnings; the
  remaining 8 diagnostics are existing `deprecated_member_use` infos.
- `ChoshiDesk Build & Release` run `47595696474`: success. Engine tests,
  generated bridge, Android arm64-v8a APK and Windows x64 release all passed.
- `ChoshiDesk Core CI` run `47595696425`: success on
  `x86_64-unknown-linux-gnu`.

### Known limits

- No tablet or emulator is attached to the development host, so on-device
  rotation/fold reporting and multi-tablet hotplug remain unverified.
- The local root `cargo check --lib` still needs `VCPKG_ROOT`; CI supplies it.
- `choshi_display_lock(preferred_id)` remains a single-target API. The
  per-device entries from `monitors_json` are what the shell uses; a later
  slice can add per-device locking and the draggable arrangement canvas.
- The reporter emits `fold_state` (the `PanelMetrics` field name); the
  requirement's `current_fold_state` wording is mapped to that field.
- Interface/DPI Scale (requires future Android client update).

## Milestone 8 — v0.2 guided setup and per-device controls (slice D)

### Desktop

- The **Device** rail entry opens `choshi_device_panel.dart`: display and
  scaling (match the tablet, resolution presets through the engine, interface
  scale, refresh, extend/mirror, rotation lock), picture (upscaler, static
  crispness, five colour sliders, four presets) and stream/input (automatic or
  manual bitrate, low-latency, input mode, pressure curve, tilt, hover cursor,
  keyboard source).
- Every value is per serial: `choshi_device_settings.dart` stores one JSON map
  under the `choshi-device-settings` local option, so two tablets keep
  different setups and the choice survives a reconnect.
- Home now leads with the setup card: step 1 installs the driver and, once
  installed, adds or removes the screen; a declined UAC prompt is detected from
  the install result and replaced with the plain-English retry sentence.
  Step 2 lists every claimed device with its reported panel, or the three
  plain-language cable steps when nothing is connected; each row links to that
  device's controls. Step 3 starts or stops the link.

### Android

- The second-screen hero is now a status card ("Ready to connect" /
  "Connected to your PC") with a **Controls** button, followed by plain USB and
  Wi-Fi cards. The old fixed-size and telemetry wording is gone.
- `choshi_device_sheet.dart` opens a bottom sheet with the same picture,
  screen and input groups. The five colour sliders drive the live shader
  directly; the other choices are stored per device.

### Not yet backed by the engine

- Resolution, driver install, link start/stop, session list and panel metrics
  are wired to the engine. Picture, bitrate and input values are wired by
  Milestone 9 below.

## Milestone 9 — v0.2 SuperDisplay study and live control channel (slice E)

### Reverse engineering

- The installer is an **Advanced Installer 17.0 (Caphyon)** bootstrapper, not a
  WiX Burn bundle; its own `/extract` switch produced `superDisplay.msi`,
  `superDisplay1.cab` and `superDisplay.aiui`.
- The 41-file payload is in `..\reference\REPORT\win-payload\`: native
  `MirrorService.exe`, .NET/WPF `MirrorSettings.exe`, the IddCx 1.2 UMDF display
  driver, HID/HID-bus drivers, the WPD filter, `Wintab32.dll`, `adb.exe` and
  `xaudio2_9redist.dll`.
- `MirrorSettings.exe` was decompiled with ILSpy; it only controls the service,
  Wintab and the `DisableAOAP` / `DisableADB` / `ConnectHotspot` registry flags.
- `MirrorService.exe` imports D3D11, DXGI, Media Foundation, WinUSB and HID;
  strings confirm `KELOCUBE_MIRR_004`, `AOAPTransport`, `MirrorClient`,
  `DisplayClient`, `SourceTransform` and `Configuring encoder %ls (%d*%d, q=%d)`.
- The display INF declares `UmdfExtensions = IddCx0102`, so the virtual monitor
  is an IddCx 1.2 user-mode driver, not a WDDM mirror driver.
- **SuperDisplay has no picture, shader or bitrate message.** The host encoder
  takes a quality value from the client's `Configure` packet and the `qH264`
  registry value; colour controls are local to the Android renderer. The
  reports are in `..\reference\REPORT\` (`00`–`09`), with jadx/apktool output
  and the extracted host under `win-payload` / `win-decompiled`.

### Implementation

- `crates/choshi-core/src/input_lane.rs`: `CSH1` control frame
  (magic, little-endian length, UTF-8 JSON) with a 4 KiB cap.
- `crates/choshi-core/src/lane.rs`: desktop writer, per-serial cache and replay
  on reconnect, plus a test that the frame survives until the lane connects.
  Cache insertion, direct writes and reconnect replay share the writer lock, so
  an older cached block cannot land after a newer one. `static_crisp` is parsed
  from the block and gates `take_sharp_frame_request`; `bitrate_kbps` is also
  parsed there, alongside `choshi_bitrate_manual`.
- `crates/choshi-core/src/tablet_lane.rs`: tablet reader, latest-block storage,
  `control_json()`, and a test that a desktop frame reaches the tablet.
- `src/flutter_ffi.rs`: `choshi_control_send`, `choshi_bitrate_manual` and the
  Android `Java_ffi_FFI_choshiControlSettings` export.
- Android: `ChoshiShaderParams` gained `cas`; `ChoshiGlRenderer` gained a
  `uCasEnabled` uniform that bypasses CAS; the shader model applies remote
  sharpness, contrast, black floor, gamma, saturation, CAS and interface scale.
- Tablet input: `choshi_express_input.dart` applies input mode, pressure curve,
  tilt and hover-cursor flags from the block, and applies the tablet sheet's own
  input settings immediately. Both sides only apply a block when it changes, so
  a local tablet choice is not undone by an unchanged desktop block.
- Interface scale: removed from the UI (known limit, see below).
- Desktop: the device panel pushes the block on every change and on device
  load; `video_qos.rs` treats a manual target as authoritative instead of a
  ceiling.
- Web: `flutter/lib/web/bridge.dart` has no-op counterparts for the two new FFI
  calls so the Web target still compiles.

### Verification

- `cargo test -p choshi-core`: 63 passed, 0 failed.
- `dart analyze` on every modified Dart file: 0 errors, 0 warnings (only
  pre-existing deprecation infos).
- Ghidra 12.2 / Temurin 25 decompiled 1734/2111 `MirrorService.exe` functions
  and 2731/2890 `superdisplay_display.dll` functions into
  `..\reference\REPORT\ghidra-out\win\`; the host parser confirms the asymmetric
  framing, the `Configure` layout and the absence of a shader/bitrate message.
- Root `cargo check --lib` remains blocked locally by the missing `VCPKG_ROOT`;
  the CI Windows and Android jobs supply the toolchain.

## Next step

1. **Install from the v0.1.0 release.** Download
   `ChoshiDesk-android-arm64.apk` to the S5e and
   `ChoshiDesk-windows-x64-portable.zip` to this host. The tag run and release
   are green; the device checks below are the remaining verification.
2. **Device test Step 1 on the S5e.** Hardware keyboard through the USB-C hub:
   letters/digits, modifiers on both sides, arrows/Insert/Delete, F1-F12,
   autorepeat (must not multiply), Japanese/US layout differences, and unplug
   mid-Ctrl to confirm `release_keys` clears it. Re-check pen pressure/tilt,
   three-finger touch, hub mouse + wheel mid-drag, and a cancelled contact.
   Flutter event delivery and the coordinate mapping are the unverified parts.
3. **Build the root crate and analyze Flutter once the environment allows it.**
   Install vcpkg with `VCPKG_ROOT` set, then run `cargo check --lib`; the
   `bridge` job now supplies the native bridge before `flutter analyze`.
   The modified server hooks and the Dart key map are inspection-verified only.
4. **Validate the monitor anchor end to end** once the `CHOSHI_VDD_01` driver
   ships. `libs/virtual_display` already loads the prebuilt
   `RustDeskIddDriver`; the hardware ID and 16:10 EDID live inside that binary.
   Confirm `Display::name()` equals the Windows `\\.\DISPLAYn` string on this
   host and that `display_lock::enumerate()` reports the EDID hardware ID, then
   hotplug an HDMI display while streaming and check the published list keeps
   the tablet in slot 0 and the capture follows it.
5. **Device-test Milestone 3 on the S5e.** The code is implemented; verify that
   the `MediaCodec` path starts on a real H.264/H.265 session, that the first
   texture appears without a black frame, that pen/scroll remain responsive
   while the native texture is presented, and that each slider visibly changes
   the output. Then force a decoder error (rotate/background the app) and
   confirm software decode resumes and recording still receives frames.
6. **Milestone 4 is implemented.** Run the real-device checklist above: cable
   badge, ADB start, display lock and presets, pen/touch/hub passthrough, the
   shader pill, all four themes and the Wi-Fi fallback. Rebuild the website
   with `python build.py` after any content change.
7. `ChoshiAudio` virtual render endpoint (48 kHz stereo Opus, video clock)
   remains outside this repo until a signed driver/APO exists.
8. **v0.2 universal multi-device work.** Slice C is complete as of
   2026-12-06: per-device transport and ports, panel reporting, per-device
   display targeting and the registry-bound sidebar are in. Slice D (desktop and
   tablet controls) and Slice E (SuperDisplay RE) are implemented as of
   2026-12-07; the picture/bitrate/input/scale block travels on the `CSH1`
   express frame. Remaining: a per-device display lock for more than one
   `CHOSHI_VDD_01` instance and the draggable arrangement canvas.
9. **Device-test Slice D/E on the S5e.** Change every picture slider and the CAS
   toggle on the tablet pill and confirm the GLES output changes; set a manual
   bitrate and confirm the encoder target is pinned; switch pen/touch modes and
   confirm touch suppression; toggle tilt/hover and confirm the pen records.
   Unplug and replug the cable after a change to confirm the desktop lane
   replays the cached block.
10. **Device-test Slice E controls (sliders, CAS, manual bitrate, pen modes).**
    Run the real-device checklist from item 9 above on the S5e.
