---
title: Download ChoshiDesk
description: Windows and Android builds, what each archive contains, and where the source lives.
---

ChoshiDesk ships as two halves: the Windows client that owns the display and the pen, and the Android app that draws the stream and reports the stylus. Both are built from the same repository, versioned together, and carry the same AGPL-3.0 licence.

<div class="platform-grid" markdown="1">

<div class="card platform-card" markdown="1">

### Windows

Windows 10 1809 or newer, x86_64.

- Portable folder — unzip and run `choshi.exe`
- Installed build — per-user install, Start-menu entry
- The virtual display driver installs separately, with one elevation

[Download for Windows](https://github.com/ValiantZippu/ChoshiDesk/releases/latest){ .btn .btn-primary .btn-sm }

</div>

<div class="card platform-card" markdown="1">

### Android

Android 9 or newer, arm64-v8a and armeabi-v7a.

- One universal APK
- USB debugging enabled once (see [Install](/install/))
- No Play Services, no Firebase, no network permission used by the link

[Download for Android](https://github.com/ValiantZippu/ChoshiDesk/releases/latest){ .btn .btn-primary .btn-sm }

</div>

</div>

## What is in a release

| File | Target | Notes |
| --- | --- | --- |
| `choshi-windows-x86_64.zip` | Windows | Portable client, driver package beside it |
| `choshi-windows-x86_64.msi` | Windows | Per-user install, Start-menu entry |
| `choshi-android.apk` | Android | Universal APK, arm64-v8a + armeabi-v7a |
| `choshi-vdd.zip` | Windows | IddCx virtual display driver |
| `SHA256SUMS.txt` | — | Checksums for every artefact above |

## Verify a download

Every release publishes a checksum file. Compare it before you run anything:

```powershell
Get-FileHash .\choshi-windows-x86_64.zip -Algorithm SHA256
Get-Content .\SHA256SUMS.txt
```

On Android, the APK signing certificate should match the one described in the repository's `fastlane` metadata. A mismatched signature means the file did not come from a release build.

## Build it yourself

The whole client builds from source; nothing in the release pipeline is closed. See [Building on Windows](/docs/build/windows-build/) and [Building for Android](/docs/build/android-build/).

## Older versions

Releases are never deleted, so a build that worked on your desk stays downloadable. If a new version regresses your tablet, install the previous tag and [open an issue](https://github.com/ValiantZippu/ChoshiDesk/issues) with the model and the cable you used.
