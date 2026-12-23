# 20. A workflow skips its runs while a connection is refused

2026-12-11. The owner's decisions on the failing banner's "the next one is skipped until the
connection works" (FRICTION 2026-12-11, One workflow's failing banner).

## Why

A workflow whose connection lost its key fails every run its triggers start: a schedule each
minute, a webhook on every call. Each run is a failed row, a bell for its owner, and a call the
other side refuses again. The design's banner says the next run is skipped until the connection
works, but nothing said when a connection counts as failing, what makes it work again, or what a
skipped start leaves behind.

## The decision

1. **Refusals in a row, per workflow and connection.** A run's call that the other side refuses
   (401 or 403), or that "Who may use it" refuses (`:not_here`, `:unattended`), adds one to the
   workflow's streak of that connection (`MishkaAutomation.RefusedStreak`, one upsert that counts
   in the database), once per run, and never for a sandbox run. It is not one static number: the workflow's own "Refused calls before its
   runs are skipped" (Settings tab, `refused_before_skip`), else the site's row "Refused calls
   before runs are skipped" (`automation.runs.refused_before_skip`, 3). The builder's Workflow tab
   keeps the run limits a version carries; this one is the workflow's own, so it is set only on
   the Settings tab.
2. **A skipped start is a run.** When the streak reaches the number, the workflow keeps a flag
   (`skipping_connection_id` with the connection's name and the count,
   `MishkaAutomation.Resources.Fragments.WorkflowSkips`) and the connection `skipping_since`. A
   trigger's start then makes a run in the new state `skipped`, already ended, whose error is
   "The connection X was refused N times in a row, so this start was skipped."; the signal is
   `skipped` with the same note. Runs (the State filter's "Skipped while a connection is
   refused"), the run's page (with Run again), the Control room and the workflow's banner
   ("Skipping runs: the connection X is refused. Test it or save a new secret.") show it. A run
   started by hand is never skipped.
3. **What makes it work again.** Any of: "Test it" answered by the other side; a new secret saved;
   a change of "Who may use it"; a run's call the other side takes; and the engine's trial, the
   connection's `:try_again`, which tests it as "Test it" does every 15 minutes while it skips
   runs (`config :mishka_automation, MishkaAutomation.Connection.Skips, try_every_minutes: 15`).
   Each deletes the connection's streaks and clears the flag of every workflow it skips
   (`MishkaAutomation.Connection.Skips.cleared/1`).
4. **The hot path stays cheap.** A trigger's start reads the flag on the workflow it has already
   read: no query is added to a start. A call that goes well reads nothing more either: it clears
   the streaks only when the connection row it already read says it was refused (`refused_at`) or
   skips runs (`skipping_since`). Counting and skipping write only on a refusal.

5. **An unknown answer decides nothing** (2026-12-23). A 429, a 5xx and no answer do not say
   whether the other side takes the secret, so they neither count nor clear
   (`MishkaAutomation.Connection.Skips.verdict/1`). Before, a 503 during the trial woke every
   skipping workflow, whose next runs were refused again, and a timeout took the connection's
   "refused" away. "Test it" says so too: a 503 is a test that failed, not one that passed.

## Consequences

- A service whose own address always answers 500 is never passed by the trial. A new secret, a
  change of "Who may use it" or a run started by hand whose call is taken still ends the skipping.
- A call the other side takes clears every workflow's streak of the connection, not only the
  caller's: a key the other side takes again works for everyone. A refusal of "Who may use it" is
  only the workflow's, so for it the cure is the change of "Who may use it", a test or a new
  secret.
- A skipped run holds no slot, queues no job and calls nothing; it counts toward the trigger's
  starts a minute, so a busy webhook makes at most that many skipped rows a minute.
- Memory runs (ADR 0017) count and skip too, with no read added to a call that goes well: a
  refusal writes the streak in the run, the node's opened connection keeps the refusal at once
  (`MishkaAutomation.Memory.Connections`), and the trigger cache keeps the workflow's flag
  (`MishkaAutomation.Memory.Triggers`, forgotten when it changes). A skipped memory start is kept
  as a run among the first failures of its minute (`MishkaAutomation.Memory.Stats.skipped/3`),
  not every one: a memory webhook may be called thousands of times a second.
- A sandbox run's refusals never count: a person trying a draft does not stop the live
  workflow's runs. A run counts once however many times its step tries: the streak keeps the
  last run it counted (`last_run`, a run's id or a memory run's key).
