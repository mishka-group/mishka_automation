# Key log filter: heir, unreadable table, metadata (2026-12-21)

Follow-up of 1c7b4d0e (#256), from its check. Files: `lib/mishka_automation/ai/auth.ex`,
`lib/mishka_automation/plugins.ex` (`ai_children/0`), `lib/mishka_automation/application.ex`,
`test/mishka_automation/ai/auth_log_test.exs`.

- **Heir.** `MishkaAutomation.AI.Auth.Heir` starts first in the app's tree
  (`Plugins.ai_children/0`, so the boundary test still finds no AI name outside the folder) and is
  the key table's heir. A killed owner leaves the table (keys still cut) to it;
  the next owner's `init/1` asks for it back (`Heir.back/1`, a request that never raises). A
  restarted heir casts `{:heir, pid}` to the owner, which calls `:ets.setopts/2`. Nothing is sent
  to `Engine.Instances` any more.
- **Never raises.** `held/2` reads the table's rows inside `cut/2`'s `catch`: a table gone after
  `:ets.info/2` saw keys drops the event (`:stop`); a table that never existed passes it.
- **Metadata.** Every metadata value is cut (`crash_reason`, its stacktrace's arguments). A term is
  walked once to see whether it holds a key (`holds?/2`) and rebuilt only then.

Gotchas: a test that kills the heir counts towards the restarts of the whole extension tree, so the
tests stop it with `Supervisor.terminate_child/2` (FRICTION.md). Waits are traces of the heir's or
owner's received messages, never time. Bench: `mix test test/mishka_automation/ai/auth_bench_test.exs --include bench`.
