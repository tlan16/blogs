---
glean_provenance: {"generation_id":"54af5876bf774223afd87c7683b3ca2a.1","generated_at":"2026-12-18T23:26:57Z","model":"Glean Assistant 577.50"}
---
# Reliable Chinese Novel Chapter Detection in Pure C Without a Regex Engine

Plain-text Chinese novels have no standard table-of-contents metadata. A naive regex like `第.*章` quickly breaks on real books: it splits chapters in the middle of dialogue, gets tricked by phrases like `第一节课` or `第一部分`, creates hundreds of empty entries when a file begins with a pasted table of contents, or fails entirely on novels that use numbered headings like `1、标题`.

Rather than bundling a heavy regex engine like PCRE2 (~150 KB) into our native library, we implemented a standalone pure-C chapter detector (`txt_chapters.h` and `txt_chapters.c`) modeled on Legado's `txtTocRule` patterns and `FnRead-TOC-Engine`'s multi-rule voting approach.

## Multi-Rule Voting Instead of One Greedy Pattern

Mixing every possible heading format into a single pattern causes false splits whenever a standard `第一章` novel happens to contain a numbered list in the prose. Instead, the detector evaluates four focused C UTF-8 matchers across every line and votes on which format the book actually uses:

* Rule 0 (Standard Chinese): optional decorative prefixes (`※`, `【`, `═`, `★`, `☆`), `第` followed by Arabic or Chinese numerals (`〇零一二两三四五六七八九十百千万壹贰叁肆伍陆拾佰仟`), and a chapter unit (`章`, `回`, `卷`, `节`, `集`, `部`, `篇`), plus standalone markers like `序章`, `楔子`, `前言`, `引子`, `终章`, `后记`, `尾声`, and `番外`.
* Rule 1 (Arabic numbered headings): lines like `1、标题`, `001 标题`, or `12.标题`.
* Rule 2 (Chinese-numeral headings): lines like `一、初见` or `十二 离别`.
* Rule 3 (Special symbols and English): lines starting with `☆`, `★`, `✦`, `✧`, or `Chapter N`.

If Standard Chinese matches at least twice, it wins immediately; otherwise the rule with the most matches (at least two) is selected. If no heading pattern hits cleanly, the detector falls back to splitting the book into roughly 5,000-Chinese-character sections along paragraph boundaries so the reader never stalls on a single giant chapter.

## Guarding Against Real-World False Positives

Four targeted guards eliminate the most common chapter-splitting mistakes seen in Chinese web novels:

* Line length cap (60 codepoints for standard Chinese headings, 45 for numbered headings) prevents dialogue lines containing `第一章` from triggering a split.
* Unit-specific negative checks mirror Legado's battle-tested exclusions: `节` rejects `节课`, `集` rejects `集合` and `集和`, `部` rejects `部分`, `部赛`, and `部游`, and `篇` rejects `篇章`.
* Volume-closing footer rejection filters out lines such as `【第一卷——完】`, `第一卷 完结`, or `第一部 终` by inspecting the remainder after the unit and rejecting lines that consist solely of separators, closing words (`完`, `完结`, `终`, `结束`), and trailing brackets.
* Front-TOC skipping (`skipFrontTOC`) detects pasted tables of contents at the top of a file: if five or more consecutive heading matches each have fewer than 50 bytes of body text between them, that block is skipped instead of producing empty chapters.

Finally, any single chapter exceeding 30 KB of UTF-8 text is automatically divided into numbered sub-parts along paragraph boundaries so scrolling remains responsive.

## Performance and Footprint

Written as direct UTF-8 pointer checks in C with zero regex compilation overhead, the entire module compiles to a few kilobytes of machine code, processes multi-megabyte novels in milliseconds, and has no JNI or platform dependencies.

*Co-authored with AI from Glean · gen:54af5876bf774223afd87c7683b3ca2a.1 · 2026-12-18T23:26:57Z*