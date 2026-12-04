---
title: Privacy
description: What the site collects, what the app collects, and why the answer is the same for both.
---

## The short version

The website sets no analytics, no tracking pixels and no advertising cookies. The app has no account system and no telemetry. Neither sends your data anywhere you did not choose.

## The website

This site is a set of static files. There is no server-side application, no database and no login. The only thing it stores in your browser is your theme preference, kept in `localStorage` under a single key:

```
choshi:theme
```

That value never leaves your machine. It holds the base mode, the accent id and whether glass surfaces are on.

Fonts are served from the site itself, except JetBrains Mono, which is fetched from Google Fonts. That request discloses your IP address to Google, as any font request does. Chiru — the face the site is actually set in — is bundled locally and never fetched.

If the site is served by GitHub Pages, GitHub may log standard request metadata under its own [privacy statement](https://docs.github.com/site-policy/privacy-policies). That is the host's behaviour, not something this site adds.

## The app

The link runs over a USB cable, between two devices you own. There is no rendezvous server, no relay and no cloud in the path.

- **No account.** Nothing to sign in to.
- **No telemetry.** No usage events, crash reports or identifiers are sent anywhere.
- **No network requirement.** The link works with Wi-Fi and mobile data off.
- **No microphone capture.** Audio travels from the PC to the tablet. The reverse path is off unless you deliberately enable it.

Settings are stored locally: beside the executable in portable mode, or under `%APPDATA%\ChoshiDesk` when installed.

## Logs

The client writes a local log for troubleshooting. It stays on your machine. It contains device model, cable speed, forward ports and error states — not window contents, not keystrokes, and not pen samples.

## Children

The app is not directed at children and collects no personal data from anyone, of any age.

## Changes

If this policy ever changes, the change lands in the repository first and appears here with the rest of the site on the next build. There is no mailing list to notify you, because there is no mailing list.
