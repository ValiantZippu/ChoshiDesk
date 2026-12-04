---
title: Building on Windows
description: Toolchain, features and the commands that produce the Windows client.
---

## Toolchain

- Rust stable, `x86_64-pc-windows-msvc`
- Visual Studio Build Tools with the C++ workload
- LLVM (the `kcp-sys` build script needs `libclang`)
- Flutter stable, for the interface
- Python 3, for the build helper

Install the Rust target if it is not already present:

```powershell
rustup target add x86_64-pc-windows-msvc
```

`libclang.dll` must be on `PATH` or findable by `LIBCLANG_PATH`. A missing libclang is the most common build failure on a fresh machine.

## Check the core first

`choshi-core` is where the link and the pen live, and it compiles independently of the Flutter shell:

```powershell
cargo check -p choshi-core
cargo test -p choshi-core
```

Seven unit tests cover the packet layout, the USB speed mapping and the bridge state machine.

## Build the client

```powershell
cargo build --release --features flutter
```

The Flutter front end is built separately and packaged beside the executable. The project's `build.py` drives the whole sequence, including the bridge bindings.

## The virtual display driver

The driver is a separate solution under the display driver directory. It needs the Windows Driver Kit and a test-signing certificate for local builds:

```powershell
msbuild choshi-vdd.sln /p:Configuration=Release /p:Platform=x64
```

Test-signed drivers require test-signing mode. Release builds are signed through the normal pipeline; do not ship a test-signed package.

## Common failures

| Failure | Cause |
| --- | --- |
| `Unable to find libclang` | LLVM not installed or not on `PATH` |
| `link.exe not found` | Build Tools missing the C++ workload |
| Flutter bridge symbols missing | Bindings not regenerated, or the wrong feature set |
| Driver will not load | Test signing off, or the package is unsigned |

## Notes

- Cargo is not always on `PATH` in a fresh shell; use the rustup proxy or add `%USERPROFILE%\.cargo\bin`.
- The `.cargo/config.toml` in this repository sets static CRT for the MSVC target. Leave it alone unless you know why you are changing it.
- A `patch for the non root package will be ignored` warning is expected and harmless.
