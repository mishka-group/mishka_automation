# 1. The workflow engine is our own, on Ash and AshOban

The engine is built on Ash resources, `ash_state_machine` and AshOban, not on jizoku: jizoku's graphs
must be acyclic and its approval cannot be combined with fan-out, and Mishka Automation needs both
loops with a cap and human steps inside fan-out. jizoku stays an optional plugin for flows that fit
it (owner, 2026-11-11; the reasons are in the first comment of issue #2).

How the engine is shaped, and why Jido.Durable is not used: ADR 0003.
