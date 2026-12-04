---
title: License
description: ChoshiDesk is distributed under AGPL-3.0, with the upstream RustDesk notices intact.
---

ChoshiDesk is free software, distributed under the **GNU Affero General Public License, version 3 (AGPL-3.0)**.

The full text ships in the repository root as `LICENCE`, and is also available from the [GNU project](https://www.gnu.org/licenses/agpl-3.0.html).

## What that means in practice

- You may run, study, share and modify ChoshiDesk.
- If you distribute a modified version, you must publish its source under the same licence.
- If you run a modified version as a network service, users of that service must be able to obtain its source.
- There is no warranty. The software is provided as is.

## Upstream notices

ChoshiDesk is a fork of [RustDesk](https://github.com/rustdesk/rustdesk), which is also AGPL-3.0. Its copyright notices and licence headers are kept in the files that came from it. A fork does not get to sand them off.

## Third-party components

Dependencies keep their own licences. The important ones:

| Component | Licence |
| --- | --- |
| RustDesk session stack | AGPL-3.0 |
| Flutter / Dart packages | BSD-3-Clause |
| windows-rs | MIT / Apache-2.0 |
| Tokio | MIT |
| Chiru typeface | See the font's own licence file in `assets/fonts/` |

A full dependency manifest is generated for every release.

## Contributing

By submitting a change you agree to license it under AGPL-3.0. There is no separate contributor licence agreement; the inbound licence is the outbound one.
