---
title: About ChoshiDesk
description: Why a tablet makes a better second screen than a spare monitor, and why the link is a cable instead of a cloud.
---

A spare monitor is a rectangle you look at. A tablet is a rectangle you can *touch*, hold in your hand, and draw on. For anyone who sketches, annotates, takes notes or reviews a document with a pen, that difference is the whole point — and yet the tablet usually sits next to the laptop doing nothing.

ChoshiDesk exists to wire it in.

## The idea

One cable, one second screen, and a stylus that Windows believes is a stylus. Not a remote desktop you squint at, not a mirror of the laptop panel, not a cloud service that needs an account before it will show a single frame. The tablet becomes a monitor with its own resolution and DPI, and the pen becomes a pen with pressure, tilt, barrel and eraser.

That is a small product on purpose. It does one thing, and it does it over the cheapest reliable transport there is: a USB cable and the ADB server that Android already ships.

## Why local only

The moment a second screen depends on a relay, three things get worse: latency, privacy, and the ability to work on a train. ChoshiDesk has no rendezvous server in the path. The cable is the network. Your windows, your stylus samples and your audio never leave the desk.

This is also why the fork cut so much of its upstream. The upstream client is an excellent remote-desktop product, and ChoshiDesk keeps its encryption, session protocol, file transfer and tunnelling — but the parts that assume the internet is the transport are not in the way of the cable.

## What it is built from

ChoshiDesk is a cleanroom fork of an established AGPL-3.0 remote-desktop client, written in Rust with a Flutter interface. The link layer, the USB inspection, the dual-lane socket pair and the Windows Ink injection live in a dedicated `choshi-core` crate; the rest of the client is the proven upstream session stack. The [credits](/credits/) page names the upstream project and keeps its attribution.

The visual language is shared with the rest of the suite: Chiru as the single typeface, four monochrome themes, and no Material component kit. The website you are reading is built from the same tokens as the app.

## Who builds it

One developer, in the open, under AGPL-3.0. There is no company behind the name and no plan to add one. If that changes, it will be written here first.

## What it is not

- **Not a remote desktop.** It extends your desktop over a cable; it does not reach a machine across the internet.
- **Not wireless-first.** Wi-Fi is a fallback at best. The product is the cable.
- **Not a tablet OS.** The Android app is a thin, quiet surface that draws and reports input.
- **Not a subscription.** There is nothing to subscribe to.
