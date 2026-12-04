---
title: Credits
description: The projects, fonts and specifications ChoshiDesk is built on top of.
---

ChoshiDesk is a fork, and it is honest about it. The heavy lifting was done by other people; this page names them.

## Upstream

- **[RustDesk](https://github.com/rustdesk/rustdesk)** — the session stack, encryption, file transfer and tunnelling that ChoshiDesk forked. Without it there would be no client to extend.
- **[Flutter](https://flutter.dev)** and **[flutter_rust_bridge](https://cjycode.com/flutter_rust_bridge/)** — the interface layer and the Rust bridge.
- **[Tokio](https://tokio.rs)** — the async runtime every socket in the link runs on.

## Windows

- **[windows-rs](https://github.com/microsoft/windows-rs)** — the Win32 and IddCx bindings, including the synthetic pointer APIs behind the pen.
- **Microsoft's [Indirect Display Driver](https://learn.microsoft.com/windows-hardware/drivers/display/indirect-display-driver-model-overview)** documentation — the model the virtual monitor follows.

## Android

- **The Android Debug Bridge** — stock platform tools, used as the transport rather than replaced.
- **[Android Open Source Project](https://source.android.com)** — the input and display stack the tablet side speaks to.

## Type and design

- **Chiru** — the single family used across the site and the client, covering Latin, kana and kanji in one face.
- **[JetBrains Mono](https://www.jetbrains.com/lp/mono/)** — code and labels in the documentation.
- **The monochrome theme system** — four base modes, no accent wheel, shared between the app and this site.

## Reference material

- **[USB 2.0 and 3.2 specifications](https://www.usb.org/documents)** — the link-speed reporting the cable badge is based on.
- **[Windows Ink](https://learn.microsoft.com/windows/apps/design/input/pen-and-stylus-interactions)** — pen and touch behaviour the injection aims to match.

## Licence

All third-party code keeps its original licence. The combined work is distributed under **AGPL-3.0**; see [License](/license/) for the full text and the obligations that come with it.
