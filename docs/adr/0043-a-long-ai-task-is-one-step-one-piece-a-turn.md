# 43. A long AI task is one step, one piece a turn, its turns are rows

2026-12-21. #260, the plan on #18, the loop chosen on #7.

## Why

An agent step (`ai.agent`) lets a model call tools for several rounds. A round can wait hours on a
person (a tool that asks first), a node can stop between rounds, and every round is a model call
that costs money. Kept in one long Action, a wait would hold a job and a crash would start the
conversation again and bill its rounds twice. Kept in the engine's checkpoint, the conversation
would be lost on the first resume (a resumed step starts a fresh step run with no checkpoint).

## The decision

1. **One step, one piece a turn.** `AshAi.ToolLoop` runs one model call and its tools, then the
   piece answers `{:ok, %{continue: %{"turn" => n}}}` (a new job for the next turn) or waits on a
   decision card. The loop is told `max_iterations: :infinity` and halted at its first
   `{:iteration, _}` event, so a piece never holds two model calls.
2. **Each turn is a row** (`MishkaAutomation.AgentTurn`, key `run:step:visit:turn`): the turn's
   messages as `AshAi.Transcript` parts, its text, the calls with their state (ran, approved,
   denied, refused, capped, failed, asked), the calls still pending, the Durable id of the
   piece that asked, and what the call cost. A piece reads the step's turns in one query and rebuilds the
   conversation from them, so the next round's prompt starts with the round before it.
3. **Resume by the turn's state.** A turn `:asking` with a new card answer goes on with that
   answer as the loop's `approvals`; a job of the piece that asked, run again, has
   the same Durable id (`context.piece_id`) and opens the card again. Two cards answered with the
   same words are still two answers.
   A turn `:answered` ends the step. A turn with pending calls runs them before a new model call.
4. **Never bill a turn twice.** The usage row's key is the turn's (`Spend.key(run, step, visit,
   turn, 0)`) and is an upsert, and a turn already saved is never called again.
5. **Tools go through the hub's door** as the person who started the run
   (`Hub.Call.verdict/3` before the call, `Hub.Call.run/4` with `asked:` after a card), with the
   level's gate (`Trust.Gate.cell/2`) and the plugin event `"automation:ai:tool:before_call"`.
   A skill's file is read inside the loop too (`read_skill_file`), but it is no hub tool: it
   counts under the cap on tool calls and has the skills' own limit of three files a step,
   counted from the turns' rows (#275).
6. **Caps** (rounds, tool calls, minutes, cost) end the step with outcome `capped` and a log
   line that says which.

7. **The message kept is the answering model's** (#274). The loop builds the assistant's message
   with the builder of the job's model; when the job's fallback answered on another wire,
   `Agent.Wire.rebuilt/2` puts the message `AI.Call` built in its place before the turn is kept.

## What it costs

- A tool that was running when the node stopped is not run again, and its end is not known: ADR
  0044 (#273) saves the turn before its tools and keys each call.
- The engine writes a step's log lines only with its done answer, so the `model_call` lines of
  every turn are written at the end, not as each turn ends (the usage rows and the Turns tab are
  live).
- One attempt that asked a person is two step runs: the one that waited, which stays `waiting`,
  and the one that woke and ran to the end, through every later card (#266). The first is a record,
  not a step that still waits; "What each step did" says "Waited, went on below" on it, and the
  journal writes one line a wait, not one a step run.
- A wait answered in a resumed piece needs a new Durable id: `Walk` now slices once before such a
  wait (`StepRun :slice`).
