# 1. The workflow engine is our own, on Ash and AshOban

The engine is built on Ash resources, `ash_state_machine` and AshOban, not on jizoku: jizoku's graphs
must be acyclic and its approval cannot be combined with fan-out, and Mishka Automation needs both
loops with a cap and human steps inside fan-out. jizoku stays an optional plugin for flows that fit
it (owner, 2026-11-11; the reasons are in the first comment of issue #2).

How the engine is shaped: ADR 0004 (`Jido.Durable` runs each piece, AshOban hosts it, Ash rows are
the record), which supersedes ADR 0003. jizoku itself is being deprecated: its work moved into
Jido core.
