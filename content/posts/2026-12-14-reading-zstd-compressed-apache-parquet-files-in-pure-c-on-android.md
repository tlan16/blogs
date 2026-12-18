+++
title = "Reading Zstd-Compressed Apache Parquet Files in Pure C on Android"
date = 2026-12-14
+++

When building a personal home energy dashboard on Android, the backend already stored interval electricity usage as compact, Zstd-compressed Apache Parquet files. Pulling Apache Arrow or Hadoop-derived Parquet libraries into an Android app would have exploded APK size and dragged in dozens of JVM dependencies for a single read-only table.

Instead, we wrote a focused, pure-C Parquet reader (`energy_parquet.c`) and statically linked it alongside `libzstd` inside the app's single shared native library.

## How Much of Parquet Do You Actually Need?

Apache Parquet has a large specification, but a well-defined producer (interval timestamps, day buckets, series labels, and kilowatt-hour floats) only uses a clean subset of the format. Implementing just what the schema needs took roughly 665 lines of dependency-free C:

* Footer parsing via a minimal Thrift Compact Protocol reader (varints, zigzag decoding, field deltas, and list/struct headers)
* Page decompression supporting both uncompressed pages and Zstd (`CODEC_ZSTD`) via statically linked `libzstd`
* Support for Data Page v1, Data Page v2, and Dictionary Pages (`PLAIN`, `PLAIN_DICTIONARY`, and `RLE_DICTIONARY`)
* Strict defensive bounds (`MAX_ENERGY_ROWS` and `MAX_PAGE_UNCOMP`) so malformed or oversized files fail safely instead of exhausting memory

## Keeping the Entire Pipeline Native

The energy tab reuses the app's existing native networking stack (`coreHTTP` + `Mbed TLS` with both Mbed TLS and Android platform certificate verification) to fetch the Parquet payload over HTTPS, decompresses and decodes the columns directly in C, and passes typed arrays across JNI to Jetpack Compose.

Because `libzstd` is compiled with `-Os`, section garbage collection (`-Wl,--gc-sections`), and hidden symbol visibility, the entire native library (TLS, HTTP, JSON, Parquet, and Zstd combined) stays remarkably small.

## Lessons Learned

You rarely need a multi-megabyte data engineering framework on mobile just to read a fixed-schema Parquet file. A narrow, bounds-checked C reader is fast, auditable, easy to maintain, and keeps an Android release APK lean.
