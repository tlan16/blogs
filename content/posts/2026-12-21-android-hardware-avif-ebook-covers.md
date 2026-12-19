---
glean_provenance: {"generation_id":"d6c7ff6275c34f018d72faa5c22007a8.1","generated_at":"2026-12-19T00:39:56Z","model":"Glean Assistant 577.59"}
---
# Zero-Dependency Hardware AVIF Encoding for Ebook Covers on Android

Android has supported native AVIF decoding in `ImageDecoder` and `BitmapFactory` since Android 12 (API 31), but encoding remains asymmetric: `Bitmap.CompressFormat` and NDK `AndroidBitmap_compress` still only offer JPEG, PNG, and WebP. Bundling `libavif` plus a software AV1 encoder like `libaom` or `rav1e` adds megabytes to the APK, which defeats the goal of saving disk space on book covers.

On modern Android devices (Android 14+), there is a zero-dependency alternative: encode a single AV1 keyframe using the platform `MediaCodec` (`video/av01`) and wrap it in an AVIF container using `MediaMuxer` (`MUXER_OUTPUT_HEIF`).

## Inspecting the Device's Hardware AV1 Encoder

Before writing any code, you can check whether your device exposes a hardware AV1 encoder or only the CPU fallback (`c2.android.av1.encoder`) by inspecting the Codec 2.0 XML manifests via `adb`:

```sh
adb shell "grep -rn 'av1' /vendor/etc/media_codecs*.xml /apex/com.android.media.swcodec/etc/media_codecs*.xml 2>/dev/null"
```

On a Pixel 8 (Google Tensor), `/vendor/etc/media_codecs_c2.xml` exposes `c2.google.av1.encoder` with limits `min="80x80"`, `max="3840x2176"`, `alignment="1x1"`, and `can-swap-width-height="1"`. Because a downscaled portrait book cover (for example `300x400`) sits comfortably inside those bounds, it encodes as a single AV1 frame with no 512x512 HEIF grid tiling required.

## The Single-Frame Platform Pipeline

Our `CoverEncoder` runs in four steps on the Android side with zero third-party dependencies:

* Single-pass decode and downscale: `ImageDecoder.decodeBitmap` with `setTargetSize` caps covers to `300x480` (preserving aspect ratio and rounding both dimensions to even numbers for 4:2:0 chroma subsampling) using `ALLOCATOR_SOFTWARE` so the full-resolution EPUB cover is never materialized in memory. Any alpha channel is flattened onto an opaque background because Android's AV1 encoders only accept opaque YUV 4:2:0 input.
* Stride-safe YUV conversion: Rather than guessing whether the vendor codec expects planar I420 or semi-planar NV12, the encoder requests `COLOR_FormatYUV420Flexible` and writes full-range BT.601 Y, U, and V samples directly into `codec.getInputImage(inputIndex)` using each plane's `rowStride` and `pixelStride`, then queues the single frame with `BUFFER_FLAG_END_OF_STREAM`.
* HEIF/AVIF muxing: After draining `INFO_OUTPUT_FORMAT_CHANGED` for the 4-byte `av1C` codec configuration (`csd-0`, with a Main Profile 8-bit 4:2:0 fallback) and the single encoded keyframe, `MediaMuxer(tmpPath, OutputFormat.MUXER_OUTPUT_HEIF)` writes an `"image/avif"` track marked `KEY_IS_DEFAULT = 1` and atomically renames the file to `cover.avif`.
* Automatic fallback: Covers smaller than `80x80` or any codec/muxer error fall back cleanly to `Bitmap.CompressFormat.WEBP_LOSSY`, while the reader and media-notification layers continue loading covers transparently via `BitmapFactory.decodeFile`.

## Tuning Hardware VBR and AV1 QP for Still Images

The main surprise when using a hardware video encoder for still images is rate control. `c2.google.av1.encoder` does not advertise Constant Quality (`BITRATE_MODE_CQ`), so it falls back to `BITRATE_MODE_VBR`. At `KEY_FRAME_RATE = 1`, hardware video rate-controllers tend to give the initial I-frame a generous burst above the per-second bitrate target.

On a real 144.7 KB EPUB cover downscaled to `300x400` (which compressed to 38 KB as lossy WebP):

* An initial VBR target of `160 kbps` with AV1 QP `100..155` produced a 78.0 KB `cover.avif` (more than double the WebP size).
* Lowering the VBR target to `48 kbps` and explicitly setting I-frame QP bounds (`KEY_VIDEO_QP_I_MIN` and `KEY_VIDEO_QP_I_MAX`, using AV1's `0..255` qindex scale) to `150..210` brought the same `300x400` cover down to 36.3 KB in 164 ms end-to-end.

Inspecting the first 16 bytes of the output file (`00 00 00 1c 66 74 79 70 61 76 69 66 ...`, `ftypavif`) confirms a valid hardware-encoded AVIF file without adding a single byte of native codec library overhead to the APK.

*Co-authored with AI from Glean · gen:d6c7ff6275c34f018d72faa5c22007a8.1 · 2026-12-19T00:39:56Z*