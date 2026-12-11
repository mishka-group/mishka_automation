# 14. Elixir expressions run through an allow-listed interpreter

Issue #128 (2026-12-11), on the script language kind of ADR 0013. Stage 1 only: conditions,
loops and Done when.

## Why

Site admins asked to write conditions in Elixir. `Code.eval_string/3` runs text with the VM's
full rights: one site's admin could read every site's data, the server's secrets, or stop the
node. `Code.string_to_quoted/2` alone makes an atom of every new name, so the atom table can be
filled. The `dune` package is an allow-listed sandbox, but its README says it is not a
sufficient security layer on a server with database access.

## The decision

1. **Our own walk of the syntax tree.** `MishkaAutomation.ElixirScript.Interpreter` parses with a
   `static_atoms_encoder` that keeps every name as text, and evaluates the tree node by node. No
   `Code.eval_*` or `Code.compile_*` is called anywhere under `lib/` (a test greps for them).
2. **A closed list of calls.** `MishkaAutomation.ElixirScript.Allowed` holds the pure functions of
   `Enum`, `Map`, `List`, `String`, `Integer`, `Float`, `Date`, `DateTime` and a few of `Kernel`,
   looked up by the names the code wrote. Left out: anything that makes an atom, and anything that
   makes text or a list many times its input in one call (`duplicate`, `pad_*`, `replace*`),
   since the memory limit meets that only after it is allocated. Every refused call is found
   before anything runs (`refused_calls/1`, also the Audit's warning).
3. **Limits in a process of its own.** A task under `MishkaAutomation.Script.tasks/0`, killed at
   250 ms, a `max_heap_size` of 8 MB counting shared binaries, 1,000 steps of the walk (a node,
   and each call of a `fn` or a capture it made), 200 nested calls, text it joins at most 16 KB,
   500 characters of code. A limit reached is `%{reason:, limit:, message:}`, told through
   `[:mishka_cms, :automation_script, :failed]` with the limit.
4. **Plain data.** A map the code builds keeps its keys as text, like the run's data. An atom
   literal is the VM's atom only when one exists and names no module, else its text, so no atom
   is made and no module can be handed to a function that takes one.
5. **Shipped as an extension would be.** `MishkaAutomation.ElixirScript` is offered on
   `"automation:script_languages"` by `MishkaAutomation.ElixirScript.Plugin`, not in the kind's
   core list, so it can move to a package of its own (the issue names a separate package; that is
   the owner's call). Off on every site until a master lists it, with its own permission
   `…:automation:script_elixir` (ADR 0013).
6. **One stop point in the walk.** A limit or a refusal deep in the walk is a `throw`, caught
   once where the task starts, with code that raises; the atom literal's lookup rescues
   `ArgumentError`, since the VM has no lookup of an existing atom that does not raise. Both are
   inside the task, never in the caller.

## Consequences

- A Done when in Elixir costs one short-lived process (a Lua one runs in the caller), under the
  group gate's row lock, at most 250 ms.
- A script step in Elixir (stage 2: the same interpreter on a restricted node with no database
  credentials) is not built; it waits on the owner (`TODO.md`).
- `Enum.sort(list, :desc)` works because `:desc` exists; an atom the VM never had is its text.
- Tests: `test/mishka_automation/elixir_script/interpreter_test.exs` (its atom test reads the
  count on a peer node of its own, since the test node's app makes atoms meanwhile),
  `test/mishka_automation/elixir_script_test.exs`, and the Audit's in `audit_test.exs`.
