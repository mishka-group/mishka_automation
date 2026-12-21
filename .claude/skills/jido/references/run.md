# Run and verify an agent

Use the [counter](../examples/counter/README.md) for the three definition
forms and [ticket triage](../examples/triage/README.md) for a Flow that returns
a reply. Both examples use Jido `3.0.0-beta.3`.
For a Phoenix host, see [Phoenix and Jidoka](phoenix.md).

## Run a turn on a value

1. Instantiate the definition with `Jido.Agent.instantiate/2` or its bang
   form. Supply an ID and any initial state the schema requires.
2. Build the input Signal with `Jido.Signal.new/3` or the agent's generated
   Signal helper for a named route.
3. Call `Jido.Agent.cmd/3` and inspect the next agent and returned Directives.
   The caller owns this value. The call does not dispatch Directives.
4. Assert the expected state, replies or Directives, and relevant error
   paths. Use a deterministic Action for a local example.

## Run under supervision

1. In an app, use its supervised Jido instance. One way to add it to the app
   supervisor is `{Jido, name: MyApp.Jido}`. In a test, start an isolated named
   instance under the test supervisor.
2. Start the agent with `Jido.start_agent/3`. Supply a unique Agent ID when
   passing a definition or module. An instantiated Agent value already has
   an ID and state.
3. Wait for readiness and send a Signal with `Jido.AgentServer.call/3`.
   Check the Turn status and read the committed state with `snapshot/2`.
   In beta.3, `{:ok, %Jido.AgentServer.TurnResult{}}` means the server accepted
   the request. Check `status: :committed` for a successful commit and read
   `reply` if the route returns one. `{:error, reason}` indicates rejection
   or a transport error. A caller timeout can leave accepted work running.
4. Stop the instance the example started. In tests, use supervision and
   bounded waits. Run only effects that the user authorized.

Use the project's installed version to confirm return values. Test effects in
a local fixture with a bounded receive or observable state. Confirm that a
failed pre-commit Turn leaves committed state unchanged. If an effect fails
after commit, check how that failure is observed and how the application
retries it. Use the [system design options](composition.md) if the check
requires recovery or a persistent store.

If only one run per Agent can execute at a time, use the same admission path
for scheduled and manual runs. Report acceptance after the runtime admits
the request. In a test, hold a scheduled run open and check how the manual
trigger reports that the Agent is busy.

## Check saved runs and published results

Keep the Agent ID stable when the runtime uses it to look up saved runs.
Check how the installed runtime binds that ID to a definition or module before
you rename the module. Check whether the runtime supports the rename. Verify
startup with an empty store and with existing run history. Read the old runs
after restart.

When a UI shows saved runs, read them through the runtime's public read API.
On connect, subscribe from the process that will receive the notification.
Then read the current list. Use a notification sent after a successful save
to read the list again. On reconnect, subscribe and read the saved list again.
Check the UI while the Agent is stopped, after a new save, and after reconnect.
Check that a failed save leaves the list unchanged and sends no save notification.

Authorize private run reads and subscriptions in the host application. If the
application publishes results, read the published records for the public UI.
Check that a saved run becomes public only after it passes the host's
publication rules.

For Jidoka headless runs with a `:result` callback, force publication to
fail after the runtime saves the outcome. Restart the runtime and replay
the same Signal. Check that it returns the saved result without a new
context lookup and calls the publication callback again. Key the publication
receipt by a stable run identity and verify that repeated callbacks write
one result.

## Find the failed stage

1. Run the handler through Exec to check the input, context, and output.
2. Run `Agent.cmd/3` on a value to check routing, state projection, and
   Directives. Examine the original state and the candidate.
3. If the value check passes and the live call fails, inspect the server's
   status, readiness, admission, and submitted Turn result. Check the
   snapshot independently of effects. Use the
   [versioned AgentServer API](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/lib/jido/agent_server.ex)
   to interpret the result and deadlines.
