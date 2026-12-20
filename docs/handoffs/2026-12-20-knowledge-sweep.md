# Handoff: the linked-memory sweep reads what changed (#245, 2026-12-20)

The plan is #228 (`docs/knowledge.md`, "Freshness" and "Scale"; ADR 0037, amended for #245).
This piece is on `master`; Document's one-line source change is on its own PR.

## What is built

- **The 15-minute sweep reads what changed** (`Knowledge.Follow`, "The sweep"): the records whose
  source `updated` is at or after the memory's cursor (`KnowledgeMemory.swept_at`) less five
  minutes of overlap, and the items of those records only.
- **The read of every id** runs once every `full_sweep_hours` of the source (a new field of
  `Knowledge.Source`, 24 by default), the first time, and every time for a source with no
  `updated`. It finds what is gone with no event (`KnowledgeMemory.full_swept_at`). Deletes with
  the core's notifier (Blog, Document) were already followed at once through `after_<destroy>`.
- **The cursors** are written by `KnowledgeMemory :swept` (forbidden to people), one bulk
  statement with no notification, keeping the memory's `updated_at`.
- **The memory form** names a source with no `updated` with "Its records do not say when they
  changed, so every check reads all of them" (`MemoryForm.system_options/0`, `Systems`'
  `reads_all`).
- **Telemetry**: `[:swept]` now carries `read` beside `followed`, and `sweep: :changed | :full`.
- **Document** declares `full_sweep_hours: 1`: its pages leave its shown read when another
  version becomes the shown one, with no write of their own.

## Tests

`knowledge/sweep_test.exs`: 10,000 ETS entries (`Test.KnowledgeShelf.ShelfEntry`, its read
enforces the CMS lock), one edited, one deleted and one locked with no write, each event missed.
Read counts: 10,000 on the first sweep, 1 after the edit, 1 again inside the overlap (not
followed), 9,999 on the daily one, which marks the deleted one gone; the locked one never reaches
a reader without `members:*`. Plus: the cursor tells nobody and keeps `updated_at`; a source
with no `updated` is read in full twice and the form says so; `full_sweep_hours: 0` is refused.

## Gotchas

- A lock a record inherits changes its reach with no write, so neither sweep re-tags it; the
  read as the reader keeps it safe (FRICTION.md).
- A source's resource should index `updated` beside its site, or the read of what changed scans.
