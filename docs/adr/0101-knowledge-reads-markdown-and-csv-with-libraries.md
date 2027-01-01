# 101. Knowledge reads Markdown and CSV with libraries

2027-01-01. A Knowledge parser turns a file or a page into blocks (`heading`, `paragraph`, `list`, `table`, `code`).
Markdown and CSV were read by our own code, line by line and character by character, and it read real texts wrong
(#418): a title with `===` under it, a quote, indented code, "1986. It rained." in a paragraph, `| - |`.
This says which library reads each format now, and what keeps a library from taking the server down.

## The decision

1. **Markdown: `mdex_native`**, the Rust library comrak behind a NIF, CommonMark with GitHub's tables. It answers a tree with
   the place of each node in the text, so a line's marks, links and code are kept as they are typed. We use it
   without `mdex`, which adds HTML, Slack and LiveView output we have no need of.
2. **CSV: `nimble_csv`**, pure Elixir. Two things stay ours: the guess of the separator, and a quote inside a field
   (`5" pipe`), which the library refuses and people write.
3. **HTML: `lazy_html` and our own walk stay.** The library does the hard part; which words are a page's own is our rule.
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
- **mdex_pure**, comrak written again in Elixir by the author of `mdex_native`. Two weeks old, "experimental" by its own word,
  and 6 to 20 times slower. It answers the same tree and takes the same options, so it is one module name away, should
  native code ever be a problem.
- **rusty_csv** and **csv**: as strict about quotes as nimble_csv, the first young, the second wrong about bare CR.
- **Our own CSV reader with its faults fixed.** About as much code as the guess and the quotes around the library, and the
  slow part would stay ours.
- **encoding_rs**, for files that are not UTF-8. Young and little used, and a guess can be wrong without anyone seeing it. Such a
  file still gets its sentence.

## What it costs

Two dependencies with their own (`mdex_core`; `nimble_options` and `rustler_precompiled` were there). The NIF is downloaded
ready made for Linux (gnu and musl) and macOS on both processors, so no Rust is needed. Licences: `mdex_native` MIT, comrak
BSD-2-Clause, `mdex_core` and `nimble_csv` Apache-2.0.

Notes are not indexed again. A note keeps its pieces until it changes, and then only the pieces that differ are new. A crawled
page whose text is now written differently counts as changed once, at its next round.
