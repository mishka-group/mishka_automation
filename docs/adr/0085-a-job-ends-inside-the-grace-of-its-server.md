# 85. A job ends inside the grace of its server

- Status: accepted
- Date: 2026-12-25
- Links: ADR 0003 (effectively once), 0045 (an effect says what a repeat does), 0084 (what follows from a run's stop), 0086 (the last writes of a server)

## Why

A deploy stops the server while steps work. Oban waits its grace (`shutdown_grace_period`, 15 seconds) and then
ends the jobs that are left, when the process that could write that down is already gone. Such a job stays
`executing`. Only Lifeline gives it back, by its age: 30 minutes in the CMS. So each deploy could leave a run
standing for about 31 minutes.

## The decision

1. **No step begins on a server that stops.** Before each step the walk asks its queue
   (`Oban.check_queue/2`, `shutdown_started_at`). A stopping one makes it yield, as at the end of its slice: its
   next job is for the next server. A step that ends within the grace is written down as always.
2. **A job that does not end puts itself back.** Its work is a process linked to it, and the job looks once a second
   whether its queue stops. 8 seconds after the stop began it ends the work and answers a snooze
   (`AshOban.Errors.SnoozeJob`): Oban writes it as scheduled for now, from the job's own process, and takes no attempt.
3. **The cut never comes later than two seconds before the grace ends,** whatever is set.
4. **A cut is a crash to the step.** ADR 0003 and 0045 hold: a keyed step is called again with its key, an unsafe one
   that was called is not. The step's own tries are not touched.
5. **The run says it.** Its journal has one `server_stopped` line for each job that was cut or lost.

It holds for the jobs that work long: a run's, a branch's and an eval suite's (`MishkaAutomation.Engine.Restart.run/3`).

## What it needs from the CMS

Corrected on 2026-12-26, after a stop of a whole server was tried (`MishkaAutomation.Test.HostNode`); the first tests
stopped Oban alone. OTP stops the CMS's processes in the reverse of the order they start in, and a job reads settings
as it writes its end.

- **The caches start before Oban** (`MishkaCmsCore.Supervision`): all of the above holds.
- **Oban starts before the caches,** as in the CMS until then: the settings are gone when the grace begins. A step
  whose call was answered in the grace fails as it writes its end, and its job is left to Oban's retry. What the
  next try does with the step is the table in `docs/when-a-step-runs-twice.md`, "in the middle of its call": an unsafe
  one fails although its call was answered.

Automation says so once in the log as such a CMS boots, with the line to move (`MishkaAutomation.LastWrites`).

## What was not chosen

- **A table of servers that live,** to find the jobs of a killed one sooner. That is a second Oban, for a case that
  is rare and loses nothing. A server that is killed waits for Lifeline.
- **A shorter `rescue_after`.** Lifeline knows only a job's age, so it would start a second copy of a job that still works.
- **An exit sent to the job.** Oban writes such an end in a process of its own, and stops the queue when no job is left
  in the same moment. The write of the last job is lost, and the job stays `executing`.

## Consequences

- The host must be given longer than the cut before it is killed, and the CMS closes its web pages before it stops Oban.
  30 seconds fit, Docker's own 10 do not: `docs/when-a-step-runs-twice.md`.
- A for-each that runs its items in one job has no place to hand over between two steps; it is cut and begins again, each
  item with its keys.
- A new trigger whose job works longer than a few seconds does its work in `Restart.run/3`.
