---
glean_provenance: {"generation_id":"3da2bee003e34c80a7fc10cee932276b.1","generated_at":"2026-12-18T23:26:57Z","model":"Glean Assistant 577.50"}
---
# Surgical Ad and Watermark Removal for Chinese Web-Novel TXT Files in Pure C

Downloaded Chinese `.txt` novels almost always carry residue from scraping and mirror sites: URLs, obfuscated full-width domains, bookmark prompts, pagination stubs, decorative dividers, and invisible zero-width watermark characters. In a visual reader, these lines are merely annoying; in an audio TTS reader, the synthesizer reads every URL and site banner aloud character by character, which immediately ruins the experience.

At the same time, overly aggressive cleanup rules can silently delete real dialogue or narrative paragraphs. To balance thoroughness with safety, we built a standalone pure-C cleaner (`txt_cleaner.h` and `txt_cleaner.c`) structured as three conservative layers.

## Pre-Pass: Invisible Watermarks and Whitespace

Before inspecting text content, each line is normalized in place:

* Strips zero-width anti-crawl characters (`U+200B` through `U+200F`, `U+2060`, and embedded `U+FEFF` BOMs) that otherwise split words inside tokenizers and TTS phonemizers.
* Trims leading and trailing ASCII spaces, tabs, carriage returns, and full-width ideographic spaces (`U+3000`).

## Layer 1: URLs and Full-Width Obfuscated Domains

Mirror sites routinely disguise domains using full-width Latin characters and Chinese periods (for example, `ｗｗｗ．ｅｘａｍｐｌｅ．ｃｏｍ`). The cleaner folds full-width ASCII (`U+FF01` to `U+FF5E`) and `。` into a lowercase ASCII scratch buffer to detect `http://`, `https://`, `www.`, and bare domains ending in common web-novel TLDs (`.com`, `.cn`, `.net`, `.org`, `.cc`, `.la`, `.tw`, `.vip`, `.top`, `.xyz`, `.icu`, `.info`) bounded by at least two domain characters before the dot and a clean delimiter after.

Deletion is surgical rather than all-or-nothing:

* If the line has fewer than 12 CJK characters or also matches ad boilerplate, the entire line is dropped.
* If a URL was injected mid-paragraph inside real prose, only the URL span is excised in place and the surrounding sentence is preserved.

## Layer 2: High-Confidence Boilerplate and Divider Lines

Two length-bounded tables catch recurring scrape artifacts without risking normal prose:

* High-confidence site and pagination phrases (capped at 120 codepoints), such as `请记住本书首发域名`, `天才一秒记住`, `手机版阅读网址`, `本站永久网址`, `本章未完，请点击下一页`, and `阅读体验更佳`.
* Short standalone end-of-chapter stubs (capped at 35 codepoints), such as `本章完`, `未完待续`, `求月票`, `求推荐票`, and `加入书签`.
* Decorative separator lines made purely of five or more repeated dashes, box-drawing characters, stars, or tildes.

## Layer 3: Catching Unknown Sites With Statistical Repeat Detection

Hardcoded keyword lists will always miss new or obscure mirror sites that stamp a unique footer at the end of every chapter. As a final pass, the cleaner hashes every remaining non-heading line between 8 and 60 codepoints into a small open-addressed FNV-1a hash table. Any line that appears verbatim five or more times across the same book is stripped automatically.

Keeping the length floor at 8 codepoints avoids touching common short dialogue lines, while catching custom site watermarks with zero hardcoded domain maintenance. Because `txt_cleaner.c` depends only on the C standard library, it can be reused directly in any CLI tool, server pipeline, or mobile app.

*Co-authored with AI from Glean · gen:3da2bee003e34c80a7fc10cee932276b.1 · 2026-12-18T23:26:57Z*