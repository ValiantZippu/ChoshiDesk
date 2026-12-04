---
title: Building for Android
description: Gradle, the two ABIs, and the one JNI rule a custom client must not break.
---

## Toolchain

- Android SDK, platform 34 or newer
- Android NDK, matching the Flutter toolchain
- Rust targets for both ABIs:

```powershell
rustup target add aarch64-linux-android armv7-linux-androideabi
```

- `cargo-ndk`, which wraps the NDK linker

## Build the APK

```powershell
flutter build apk --release
```

The Gradle build invokes the Rust targets for `arm64-v8a` and `armeabi-v7a` and packages both into one universal APK. There is no x86 build; emulators are not supported.

## The JNI rule

ChoshiDesk is a custom client, so the Kotlin classes live in `com.valiantzippu.choshidesk`. The `ffi` package is the exception: it keeps its name because the Rust exports are bound to it.

That means:

- Every `external fun` the Rust side exposes must be declared in `ffi.FFI`.
- Rust exports must use the `Java_ffi_FFI_*` form. A `Java_com_carriez_flutter_1hbb_*` export will not link in this client and the app will crash with `UnsatisfiedLinkError`.
- Any class outside `ffi` that needs an exported function calls it through `FFI`.
- A Kotlin method Rust calls must be annotated `@Keep`, or R8 renames it in release builds.

Reaching app classes by name from Rust (`find_class("com/valiantzippu/...")`) is not allowed. Rust calls back only through objects Kotlin passed in.

## Package id and signing

The application id is `com.valiantzippu.choshidesk`. Release builds are signed with the project key; a debug build cannot be installed over a release build, and vice versa.

## What the app contains

- The decoder and the render surface.
- The input reporter: touch, stylus pressure, tilt, barrel and eraser.
- A single quiet screen: link state, cable speed, pen state.
- No analytics, no ads, no third-party SDKs.

## Troubleshooting

| Symptom | Cause |
| --- | --- |
| `UnsatisfiedLinkError` on launch | An export uses the upstream `com.carriez` package |
| Rust symbols missing for one ABI | `cargo-ndk` built only the default target |
| Release crash but debug works | A called Kotlin method was renamed by R8 — add `@Keep` |
| APK installs but the link never appears | USB debugging off, or the host was not authorised |
