---
title: Two lanes
description: The bulk lane carries pixels and audio; the express lane carries input. Here is why they never share a socket.
---

The link is two TCP connections, not one. That decision is the single most important one in the transport.

## The bulk lane

Video and audio are large, bursty and tolerant of a few milliseconds. They share one stream because they share a clock: the encoder produces frames and packets against the same timeline, and multiplexing them keeps lip sync without a second scheduler.

This lane is allowed to buffer. A keyframe is hundreds of kilobytes; if the socket has to absorb it, that is normal.

## The express lane

Input is tiny and timing-critical. A pen sample is 20 bytes. A click is a few more. If those packets queue behind a video keyframe on the same socket, the user feels it immediately — the cursor lags, the stroke starts late, the click lands after the window moved.

So input gets its own forward, its own socket, and `TCP_NODELAY`:

```rust
socket.set_nodelay(true)?;
```

Nagle's algorithm batches small writes to improve throughput. For a 20-byte packet sent the moment it is generated, that batching is exactly wrong.

## The packet

The input packet is a fixed-size, packed struct — 20 bytes, no variable-length fields, no serialisation pass:

```rust
#[repr(C, packed)]
pub struct InputPacket {
    // kind, flags, pressure, tilt, coordinates, timestamp
}
```

Fixed size means the reader knows exactly how many bytes to expect, and the writer can send one packet with one `write_all`. No framing layer, no length prefix, no JSON.

## Why not UDP

UDP would avoid head-of-line blocking entirely, and on a lossy network it would be the right call. On a USB cable, loss is close to zero and ordering matters more than jitter: an out-of-order pen sample is a visual glitch. TCP with `NODELAY` on a cable gives ordering and negligible latency.

## Budget

| Lane | Payload | Behaviour |
| --- | --- | --- |
| Bulk | Encoded video, Opus audio | Buffered, adaptive |
| Express | Pointer, touch, stylus, 20 B each | Unbuffered, ordered |

The two lanes are independent: saturating the bulk lane does not delay the express lane, and a stalled video encoder does not block a click.
