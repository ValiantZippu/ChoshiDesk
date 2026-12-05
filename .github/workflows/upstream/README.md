# Retired upstream workflows

GitHub only reads workflow files directly in `.github/workflows/`, so nothing in
this directory runs. The files are kept for reference (and for anyone who wants
to sync a change back upstream) after ChoshiDesk replaced the RustDesk pipeline
with `../build-choshi.yml`.

| File | Why it is retired here |
|---|---|
| `flutter-build.yml` | Builds iOS/macOS/Linux/RISC-V targets the fork does not ship and needs upstream signing keys. |
| `flutter-ci.yml`, `flutter-nightly.yml`, `flutter-tag.yml` | Callers of `flutter-build.yml`; superseded by `ChoshiDesk Build & Release`. |
| `bridge.yml` | Bridge generation now runs inside `build-choshi.yml`. |
| `fdroid.yml`, `playground.yml`, `pr-evidence-check.yml`, `third-party-RustDeskTempTopMostWindow.yml`, `update-webpki-roots.yml`, `clear-cache.yml` | Upstream maintenance and evidence jobs with no meaning for the fork. |

`../ci.yml` stays active: it runs the Rust workspace tests on every push.
