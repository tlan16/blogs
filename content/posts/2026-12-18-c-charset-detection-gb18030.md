---
glean_provenance: {"generation_id":"3ffcbde67c9f4eafa04d760577b6adb7.1","generated_at":"2026-12-18T23:26:57Z","model":"Glean Assistant 577.50"}
---
# Rolling Our Own Charset Detection and GB18030-to-UTF-8 Transcoder in Pure C

Importing plain-text Chinese novels on Android sounds simple until you open a file downloaded from an older archive and see a screen full of garbled characters. In practice, Chinese `.txt` novels arrive in a handful of encodings: UTF-8 (with or without a BOM), UTF-16LE, UTF-16BE, and legacy GBK or GB18030.

Pulling in `libiconv` or ICU just to convert those files to UTF-8 adds roughly a megabyte of legacy codepage tables to a native library, and Android's Bionic libc does not ship GNU `iconv` tables at all. Instead, we built a standalone, zero-dependency C module (`txt_charset.h` and `txt_charset.c`) that handles detection and transcoding in a few hundred lines of C.

## Deterministic Charset Detection Without Heuristics

For Chinese novel imports, a strict, deterministic cascade handles virtually every real-world file without needing a statistical classifier:

* Check for a Byte Order Mark first: `EF BB BF` for UTF-8 with BOM, `FF FE` for UTF-16LE, and `FE FF` for UTF-16BE.
* Run a strict byte-by-byte UTF-8 validator over the entire buffer, rejecting overlong sequences, surrogate codepoints (`U+D800` to `U+DFFF`), and truncated multibyte runs.
* If the file is not valid UTF-8 and has no UTF-16 BOM, treat it as GB18030, which is a strict superset of GB2312 and GBK.

Because valid UTF-8 has tight bit-pattern constraints on multibyte sequences, accidental collisions with GBK/GB18030 Chinese prose are practically nonexistent on multi-kilobyte files.

## Compressing the GB18030 Table With Delta-Zigzag Varints

UTF-8 pass-through and UTF-16 surrogate-pair transcoding require zero lookup tables. The only table needed is the GB18030 2-byte BMP mapping (`0x81..0xFE` by `0x40..0xFE` excluding `0x7F`), which contains 23,940 `uint16_t` Unicode codepoints (47,880 bytes raw).

Because adjacent GB18030 entries often map to nearby Unicode codepoints, encoding the table as deltas with zigzag + LEB128 varints shrinks it dramatically:

* Raw `uint16_t[23940]` table: 47.9 KB in `.rodata` (44.9 KB inside an APK)
* Delta-zigzag varint table (`gb18030_delta.h`): 29.9 KB in `.rodata` (15.9 KB inside an APK)

At runtime, the decoder unpacks the 48 KB table on demand only when a GB18030 file is actually imported, converts 2-byte BMP characters via the table and 4-byte supplementary-plane sequences via the linear GB18030 offset formula, and frees the table immediately afterward.

## Keeping It Reusable

By avoiding JNI, Android headers, and external compression libraries inside `txt_charset.c`, the module compiles cleanly with any C compiler and drops into other projects with a single `frank_decode_to_utf8()` call. Everything persisted to disk after import stays uniform UTF-8, simplifying every downstream stage.

*Co-authored with AI from Glean · gen:3ffcbde67c9f4eafa04d760577b6adb7.1 · 2026-12-18T23:26:57Z*