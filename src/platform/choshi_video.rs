//! Android-native Choshi video path.
//!
//! Kotlin owns MediaCodec, the decoder SurfaceTexture and the GLES 3.0
//! post-processing pass. Rust only forwards encoded access units and keeps
//! decoding in software until Kotlin reports that a display has presented its
//! first frame, so a codec failure always falls back to the existing path.

use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        RwLock,
    },
    time::Duration,
};

use base::message_proto::{video_frame, VideoFrame};
use hbb_common::log;
use jni::{
    objects::{GlobalRef, JObject, JValue},
    sys::{jboolean, jint},
    JNIEnv, JavaVM,
};
use lazy_static::lazy_static;

lazy_static! {
    static ref SINK: RwLock<Option<(JavaVM, GlobalRef)>> = RwLock::new(None);
    static ref ACTIVE: AtomicBool = AtomicBool::new(false);
    static ref READY: RwLock<Vec<usize>> = RwLock::new(Vec::new());
}

const METHOD_SIGNATURE: &str = "(ILjava/lang/String;Ljava/nio/ByteBuffer;JZ)Z";
const LOG_INTERVAL: Duration = Duration::from_secs(5);

/// Install or clear the Kotlin pipeline object. `active == false` also drops
/// every per-display ready flag.
#[no_mangle]
pub extern "system" fn Java_ffi_FFI_setChoshiVideoSink(
    env: JNIEnv,
    _instance: JObject,
    sink: JObject,
    active: jboolean,
) {
    if active == 0 || sink.is_null() {
        ACTIVE.store(false, Ordering::Release);
        READY.write().unwrap().clear();
        *SINK.write().unwrap() = None;
        return;
    }
    let vm = match env.get_java_vm() {
        Ok(vm) => vm,
        Err(err) => {
            log::error!("choshi video: cannot obtain JavaVM: {}", err);
            return;
        }
    };
    let sink = match env.new_global_ref(&sink) {
        Ok(sink) => sink,
        Err(err) => {
            log::error!("choshi video: cannot retain Kotlin sink: {}", err);
            return;
        }
    };
    *SINK.write().unwrap() = Some((vm, sink));
    ACTIVE.store(true, Ordering::Release);
}

/// Mark one display as natively presented (or no longer presented).
#[no_mangle]
pub extern "system" fn Java_ffi_FFI_setChoshiVideoReady(
    _env: JNIEnv,
    _instance: JObject,
    display: jint,
    ready: jboolean,
) {
    let display = display.max(0) as usize;
    let mut ready_displays = READY.write().unwrap();
    if ready == 0 {
        ready_displays.retain(|item| *item != display);
    } else if !ready_displays.contains(&display) {
        ready_displays.push(display);
    }
}

/// Forward a frame when the native pipeline is installed and report whether
/// Rust may skip its own decoder for this display.
pub fn before_decode(display: usize, vf: &VideoFrame) -> bool {
    if !ACTIVE.load(Ordering::Acquire) {
        return false;
    }
    let (mime, frames) = match &vf.union {
        Some(video_frame::Union::H264s(frames)) => ("video/avc", frames),
        Some(video_frame::Union::H265s(frames)) => ("video/hevc", frames),
        _ => return false,
    };
    if frames.frames.is_empty() || !forward(display, mime, frames) {
        return false;
    }
    READY.read().unwrap().contains(&display)
}

fn forward(display: usize, mime: &str, frames: &base::message_proto::EncodedVideoFrames) -> bool {
    let Ok(sink) = SINK.read() else {
        return false;
    };
    let Some((vm, sink)) = sink.as_ref() else {
        return false;
    };
    let Ok(mut env) = vm.attach_current_thread_as_daemon() else {
        hbb_common::throttled_log!(LOG_INTERVAL, warn, "choshi video: JNI attach failed");
        return false;
    };
    let Ok(mime) = env.new_string(mime) else {
        hbb_common::throttled_log!(
            LOG_INTERVAL,
            warn,
            "choshi video: JNI string allocation failed"
        );
        return false;
    };
    let mime = JObject::from(mime);

    for frame in &frames.frames {
        let data: &[u8] = frame.data.as_ref();
        if data.is_empty() {
            continue;
        }
        let Ok(buffer) =
            (unsafe { env.new_direct_byte_buffer(data.as_ptr() as *mut u8, data.len()) })
        else {
            hbb_common::throttled_log!(
                LOG_INTERVAL,
                warn,
                "choshi video: JNI direct buffer allocation failed"
            );
            return false;
        };
        let result = env.call_method(
            sink,
            "pushFrame",
            METHOD_SIGNATURE,
            &[
                JValue::Int(display as jint),
                JValue::Object(&mime),
                JValue::Object(&JObject::from(buffer)),
                JValue::Long(frame.pts.saturating_mul(1_000)),
                JValue::Bool(frame.key as jboolean),
            ],
        );
        match result.and_then(|value| value.z()) {
            Ok(true) => {}
            Ok(false) => return false,
            Err(err) => {
                let _ = env.exception_clear();
                hbb_common::throttled_log!(
                    LOG_INTERVAL,
                    warn,
                    "choshi video: pushFrame failed: {}",
                    err
                );
                return false;
            }
        }
    }
    true
}
