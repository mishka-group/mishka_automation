# Ticket triage

This example runs the same work at four levels. It uses local data and the
consolidated Jido `3.0.0-beta.3` release.

1. `Normalize` is an Action that trims the subject. Its output schema
   rejects an empty subject.
2. `Flow` passes that subject to `Classify`. The result reference creates
   the dependency. The Flow returns `%{ticket: %{subject: ..., priority: ...}}`.
3. `Desk` routes the typed `ticket.submitted` Signal to the Flow. The route
   selects the ticket for the complete next state and for a `ticket.triaged`
   reply. `Jido.Agent.cmd/3` returns the candidate and the reply Directive.
4. A supervised `Desk` instance commits the same state. The live call returns
   a committed `TurnResult` with the reply. A failed Turn preserves the
   previously committed state and revision.

## Run the checks

Use an isolated Mix project with `{:jido, "== 3.0.0-beta.3"}` in its
dependencies. From that project, run:

```sh
mix deps.get
mix run /path/to/skills/jido/examples/triage/triage_test.exs
```

Read the [definitions](triage.exs) and [ExUnit checks](triage_test.exs) to
trace the data. Use the [doctor](../../references/doctor.md) to run a shorter
check of the same boundaries on your local installation.
