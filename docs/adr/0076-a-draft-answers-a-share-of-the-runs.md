# 76. A draft answers a share of the runs beside the live version

2026-12-25, for #342. The examples and a shadow (ADR 0075) say how a changed prompt does before anybody gets its
answer. Neither says what people make of it. For that some runs have to use it.

## The decision

- A workflow may hold **one version that is not live** and the share of its new runs that version takes: 5, 10, 25 or
  50 of a hundred. It is an ordinary `Version` with its number, marked `candidate` until a publish makes it live, so a
  run is pinned to it as to any other and the engine knows nothing new.
- **The run's own id picks**: a hash of it, the same on every node. A run keeps its version whatever happens to the
  share later. The workflow row says who shares, so a start on a workflow that shares with nobody reads nothing more.
- Both versions start alike. A draft that changes a start or the input is published instead, for a run has to be
  picked before its input is read.
- **Whoever may publish starts it.** The examples must not stop it, a step that could run in shadow did or a person
  says they go on without, and a person says yes, by name, to the steps that cannot be undone. A draft that asks a
  person less than the live version does is refused.
- **What is compared is runs**, for runs are what is picked: one went well when it succeeded, no check failed on a
  step's first answer, and nobody refused a card of it. Steps and cards of one run hang together and would count one
  mishap many times. The other counts stand beside it, and are not compared.
- The two groups are compared by Fisher's exact test, in whole numbers, and only from 20 ended runs on. It is read each
  minute, so over a long share "less than 1 time in 20" is a little more often than that. What it can do by itself is
  take a version back, which is the harmless side to be wrong on.
- **It is taken back by itself** when a check that must hold fails in a run after its rounds to fix it, when people
  refuse two of its cards as wrong, when a run of it fails and none of the live version's did in the same days, or when
  it is worse and that is unlikely to be luck. Runs that are going end on the version they began on.
- **Nothing goes live by itself.** A publish of the same draft makes that version live and keeps its number; a publish
  of another draft ends the share.
- A workflow whose runs come so seldom that even half of them would take over 60 days to be 20 may pass it over. That
  is kept with who and when, and never drawn as passed.

## What it costs

- A start that is picked reads the version, and nothing else does.
- Two reads a minute for each share that runs: over the runs of its two versions since it began, and whether one of
  them ended or had a card answered since the look before. Only then the pages that show it count again.
