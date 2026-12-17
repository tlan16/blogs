+++
title = "Building an Offline Zstd-22 EPUB Reader and Overnight Mandarin TTS Player on Pixel 8"
date = 2026-12-17
+++

Listening to long Mandarin novels overnight as a sleep aid imposes a very different set of engineering constraints than a short voice-assistant demo. The app needs to store multi-megabyte EPUBs compactly, integrate with Android's native media player, run reliably with the screen off for 5 to 8 hours inside a phone case, and keep the highlighted text in sync with spoken audio.

## Zero-Dependency EPUB 2 & 3 Parsing With Solid Zstd-22 Storage

Instead of pulling in an external EPUB library or Room database, the importer uses Android's built-in `ZipFile` and `XmlPullParser` to parse both EPUB 2 (`toc.ncx`) and EPUB 3 (`nav` XHTML) books in one pass:

* Detects DRM-encrypted files early and fails with a clear message
* Handles UTF-8, UTF-16, and legacy GB18030 Chinese encodings
* Strips ruby annotations (`<rt>`, `<rp>`) and footnote references (`noteref`) so TTS never reads superscripts or pinyin aloud
* Splits multi-chapter XHTML files cleanly along `#fragment` anchors
* Resizes embedded covers into compact WebP thumbnails (~10 to 20 KB)

For storage, all chapters of a book are concatenated into one solid UTF-8 stream and compressed at Zstd level 22 via a small JNI wrapper around the app's statically linked `libzstd`. Because Zstd shares a single dictionary across the entire novel instead of resetting per chapter, a 5 MB Chinese novel shrinks to roughly 1 MB (often smaller than the original EPUB) while still decompressing to `cacheDir` in tens of milliseconds on open. A byte-offset index in `meta.json` allows instant random access to any chapter.

## Real Pixel 8 Benchmarks: Autoregressive LLM TTS vs. Non-Autoregressive TTS

We benchmarked three offline Mandarin TTS architectures directly on a Pixel 8 (Tensor G3) before settling on the final overnight engine:

* PocketTTS-ZH-6L via LiteRT Hybrid (CPU INT8 FlowLM, CPU Mimi decoder transformer, and Mali-G715 GPU FP16 SEANet vocoder): impressive voice cloning from a short reference WAV, but autoregressive batch-1 weight streaming pushed Tensor G3 close to real-time limits, causing thermal load and occasional stuttering on long sessions.
* Kokoro-82M v1.1-zh INT8 via sherpa-onnx CPU: deterministic pronunciation and great male voice variety, but measured 1.32 RTF on Tensor G3 CPU (slower than real time).
* VITS Mandarin male (`vits-zh-hf-fanchen-wnj`) via sherpa-onnx CPU: measured 0.59 RTF on Pixel 8, deterministic reading with zero skipped words, and plenty of idle CPU margin to stay cool for 5 to 8 hours inside a case.

For short interactive clips, autoregressive LLM TTS is exciting; for all-night audiobook playback on a phone, non-autoregressive VITS won decisively on thermals, battery, and reliability.

## Native Android Media Controls, Sleep Timer, and Exact Text Sync

Playback runs inside a foreground `ReaderPlaybackService` (`foregroundServiceType="mediaPlayback"`) using Android's built-in `MediaSession` and `Notification.MediaStyle` with zero `media3` dependency bloat. This puts cover art, chapter titles, and Prev/Play-Pause/Next controls directly on the lockscreen, notification shade, and Bluetooth headphones, while a service-owned sleep timer (`15m`, `30m`, `45m`, `60m`) counts down cleanly even when the screen is off.

One subtle polish detail made reading along feel right: because `AudioTrack` buffers roughly a second of PCM ahead of the speaker, updating the active paragraph when writing to `AudioTrack` made the UI highlight jump ahead of the voice. Recording each paragraph's starting sample frame (`writtenFrames`) and advancing the highlight only when `AudioTrack.playbackHeadPosition` reaches that frame locked the text and voice together within ~80 ms.
