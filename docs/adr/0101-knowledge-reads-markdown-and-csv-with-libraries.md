# 101. Knowledge reads Markdown and CSV with libraries

2027-01-01. A Knowledge parser turns a file or a page into blocks (`heading`, `paragraph`, `list`, `table`, `code`).
Markdown and CSV were read by our own code, line by line and character by character, and it read real texts wrong
(#418): a title with `===` under it, a quote, indented code, "1986. It rained." in a paragraph, `| - |`.
This says which library reads each format now, and what keeps a library from taking the server down.

## The decision

1. **Markdown: MDEx** (`mdex`), CommonMark with GitHub's tables, with both of its parsers: `mdex_native`, the Rust library
   comrak behind a NIF, and `mdex_pure`, the same in Elixir (amended below). It answers a tree with the place of each node in
   the text, so a line's marks, links and code are kept as they are typed.
2. **CSV: `nimble_csv`**, pure Elixir. Two things stay ours: the guess of the separator, and a quote inside a field
   (`5" pipe`), which the library refuses and people write.
3. **HTML: `lazy_html` and our own walk stay.** The library does the hard part; which words are a page's own is our rule.
   A page's nesting, attributes, memory and time are limited by the parser's own limits, the same for every site; its size by the
   site's limit "Largest web page to read" (1 MB, 0.5 to 5 MB). All of it is in `MishkaAutomation.Html`, and nothing else
   hands a page to the library.
4. **Plain text and PDF stay as they are.** PDF readers are #254, a later version.
5. **One library for one format**, behind `MishkaAutomation.Knowledge.Parser`. One library for all formats answers a text
   and not blocks, and puts every format behind one native crash.

## What protects the server

A crash in native code ends the whole server, on a dirty scheduler too. Against it, for Markdown:

- comrak is Rust with next to no `unsafe` code and a fuzzer of its own, a panic is raised in Elixir and not in the server,
  and the tree is walked without recursion, so depth does not use up the stack;
- a text over 5 MB is never handed over;
- a parse ends after 5 seconds or 100 MB of native memory (the library looks at both while it works). The Elixir terms of
  the tree come on top, up to about three times that;
- it runs on a dirty scheduler, so other work goes on.

A text over a limit is read as plain text, so nobody loses a note. Is that enough for a file people upload?
Yes, by what was measured below: no text of ours made it crash or hang, while the pure Elixir reader we would take in its
place hung on ten of them. What stays is the risk of any native code, and `lazy_html` (C) and `igniter_js` (Rust) carry it
already.

## The numbers

Apple laptop, four schedulers, each run in a fresh server. "Memory" is of the whole process, of which 85 MB is an empty one.
mdex_native 0.5.2, mdex_pure 0.1.6, earmark_parser 1.4.49, nimble_csv 1.3.1.

| Text | ours | mdex_native | mdex_pure | earmark_parser |
|---|---|---|---|---|
| a note, 200 KB | 16 ms, 89 MB | 7 ms, 91 MB | 46 ms, 98 MB | 293 ms, 93 MB |
| a note, 2 MB | 247 ms, 119 MB | 80 ms, 156 MB | 697 ms, 222 MB | 6.4 s, 132 MB |
| a note, 20 MB | 2.5 s, 501 MB | 0.8 s, 678 MB | not run | not run |
| 1 MB on one line | 8 ms | under 1 ms | 8 ms | 463 ms |
| a quote 100,000 deep | under 1 ms | 43 ms, 151 MB | 457 ms, 337 MB | over 60 s |
| lists 2,000 deep, 4 MB | 40 ms | 12 ms | 154 ms | over 60 s |
| 200,000 open `[` | 1 ms | 10 ms, 122 MB | 299 ms, 365 MB | over 60 s |
| 100,000 nested links | 4 ms | 20 ms, 137 MB | 322 ms, 392 MB | over 60 s |
| a table of 1,000 by 1,000 | 19 ms | 1.5 s, 1.5 GB | 14.9 s, 3.7 GB | 26 s, 449 MB |
| bytes that are not UTF-8 | a sentence | an error | an error | raises |

The big table is why there is a memory limit: with it the table is read as plain text. 9,500 random texts made of hostile
pieces took 25 seconds, the slowest 44 ms, with no crash. 446 Markdown files of this repository and of three libraries, 4 MB,
take 830 ms, our reader 874 ms: the words left out are those of their HTML comments, and each file, written by
Capture and read again, gives the same blocks.

| CSV | ours | nimble_csv |
|---|---|---|
| a real table, 3 MB | 202 ms | 141 ms |
| a real table, 20 MB | 1.6 s, 167 MB | 1.5 s, 123 MB |
| 200 lines of 10,000 fields | 835 ms | 146 ms |
| one quoted field, 1 MB | 206 ms, 71 MB | 49 ms, under 1 MB |

What each read wrong, of the cases of #418: our Markdown reader seven, mdex_native none. Our CSV reader three
(bare CR, commas in quotes, spaces in quotes); nimble_csv reads bare CR right, and refuses a quote inside a field.
Spaces around a field are still left out, also in quotes: a cell of a note has none.

## Considered

- **earmark_parser**, pure Elixir. It cannot crash the server, but a text of half a megabyte holds it for more than a minute,
  and it is not CommonMark.
- **rusty_csv** and **csv**: as strict about quotes as nimble_csv, the first young, the second wrong about bare CR.
- **Our own CSV reader with its faults fixed.** About as much code as the guess and the quotes around the library, and the
  slow part would stay ours.
- **encoding_rs**, for files that are not UTF-8. Young and little used, and a guess can be wrong without anyone seeing it. Such a
  file still gets its sentence.

## What it costs

Four dependencies with their own (`mdex_core`; `nimble_options` and `rustler_precompiled` were there). The NIF is downloaded
ready made, so no Rust is needed. Licences: `mdex` and `mdex_native` MIT, comrak BSD-2-Clause, `mdex_pure`, `mdex_core` and
`nimble_csv` Apache-2.0.

Notes are not indexed again. A note keeps its pieces until it changes, and then only the pieces that differ are new. A crawled
page whose text is now written differently counts as changed once, at its next round.

## Amended 2027-01-01: MDEx with both of its parsers

The first decision took `mdex_native` alone. It has ready-made binaries for macOS, for Linux on x86_64, aarch64, riscv64 and
32-bit ARM, for FreeBSD and for Windows. On any other server its compile stops, and a host there could not install Automation at all. So:

- **`mdex` and `mdex_pure` are always there, `mdex_native` is an optional dependency** that the host adds
  (`mix mishka_automation.install`, or `--pure` to leave it out).
- **`config :mishka_automation, MishkaAutomation.Markdown, parser: :auto`** picks: `:auto`, as shipped, is the native parser and the
  pure one where the native cannot be loaded; `:native` and `:pure` name one.
- **`MishkaAutomation.Markdown` asks the parser itself**, by the behaviour both share (`MDEx.Parser`). MDEx picks one for the
  whole server by `config :mdex`, which belongs to the host, and has no choice for one call.
- **The limits hold for both**: 5 MB, 5 seconds, 100 MB. The pure parser takes the same budget and reads in a process of its
  own, which is stopped at a limit; then the text is read as plain text.

Both columns of the bench stand above. Over 1,225 Markdown files of this repository and its libraries the native one took 0.9 seconds
and the pure one 4.3, and the two trees were the same for every one of them, and for 60,000 random texts made of hostile pieces.
No case is known where they differ, so every case of the parser's tests, the hostile texts and the round trip through Capture run
on both, from one list.
