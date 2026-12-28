# 58. An archived workflow ends its runs

2026-12-23. #348, beside ADR 0045 (a held call waits) and ADR 0055 (what a workflow needs).

## Why

An archive stopped new starts only. A run that waited for a person went on when its card was approved,
weeks after its workflow was put away, and did steps nobody expected any more.

## The decision

1. **The runs that have not ended are stopped**, their cards with them, with the archive's reason and the
   person who archived it. This is what an archive already did to starts that waited their turn, and to a
   request to go up a level.
2. **Not at once: a minute later.** The Undo in the toast brings back the workflow with every run it had.
   Restore, later, brings back the workflow alone; "Run again" starts one of its runs once more.
3. **No card is answered in that minute.** The card says so, and the refusal is on the answer itself, so a
   page, an agent, a chat and an e-mail link meet the same one.
4. **The question before it counts** the runs it ends and the cards among them.

## Not chosen

- **To hold the runs until a restore.** A pause does that for starts, and a tool that is off for a step:
  both are over soon. An archive is for good, a restore the exception. Held runs would keep their place in
  the site's limits and their cards in people's decks for months.
- **To refuse an archive while a run goes on.** A workflow with a schedule always has one.

A paused workflow is another thing: it starts nothing new, what is under way goes on, and its cards are
answered.

## How an archive is written (2026-12-28)

`:archive` is a destroy that keeps the row: AshArchival's soft destroy, under the name it always had. It
writes `archived_at`, and the state, the reason and who in the same `UPDATE`; a check constraint of the
table holds the state and the date together.

- **A read holds no archived workflow unless `Workflow`'s `archive` block names it.** Named are the
  primary read, the engine's, the site check's, the search of the pickers, and `:archived` and
  `:master_archived`, which hold nothing else. So a run, a card, a version and a person keep their
  workflow, and a new list leaves the archived ones out without a clause of its own.
- **The real deletes stay real**, each named in the same block.
- **Everybody who follows a workflow hears an archive as `destroyed`**, with the row in it. An extension
  hears `after_archive`, and `after_save` no more.
- **A trigger's removal stays an update** (`removed_at`). Its row is read for the history of runs, by the
  builder's sync, which brings it back with its secret, and by a webhook, which says that it was removed.
  So its primary read would stay unfiltered, and with it eleven of the fourteen `is_nil(removed_at)`,
  for a `destroyed` topic, a policy and a second action in the sync more.

## The cost

Two reads for the question, one job an archive, and one query for all sites every five minutes. An
answer reads the workflow's state in the query it makes anyway.
