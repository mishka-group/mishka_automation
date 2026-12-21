# Run Jido agents in Phoenix

Start with one Phoenix request, one typed Signal, and one deterministic
Action. Identify the expected reply and any state that must survive restart.
Check APIs against the versions locked by the host.

## Choose and supervise the runtime

For core Jido, add a named `{Jido, name: MyApp.Jido}` child to the Phoenix
application supervisor before children that call it. Use that name with
`Jido.start_agent/3` and `Jido.whereis_agent/2` for resident Agents. If you
use stable Agent Addresses, configure an instance namespace. Configure and
test persistence if state or work must survive process loss. See
[execution and checks](run.md).

For embedded Jidoka, use the host endpoint. Set the database, vault key,
and data directory for the selected Jidoka build. Run the matching Jidoka
migrations before you start the runtime. Keep the vault key and data paths
stable across restarts. Follow the version of the embedded setup guide in
the selected Jidoka source. Set the host's compile-time `:jidoka, :storage`
target as required by that source. For PostgreSQL, check
`Jidoka.Migrator.current_version/0` and pin the migration version in the host
migration that calls `Jidoka.Migrator.up/1`. Keep domain migrations in the
host. For desktop SQLite, check `Jidoka.Release.Migrator.run!/0` in the tested
source, before you start the runtime.

In a fresh host, resolve shared dependency versions together and compile
with the host's storage settings. Check which dependencies the selected
revision needs to compile its router, including for an API-only host.

If the selected version supports host declarations, define a runtime child.

```elixir
defmodule MyApp.AgentRuntime do
  use Jidoka, otp_app: :my_app

  @impl Jidoka
  def agents, do: [{"ticket-triage", MyApp.Triage}]
end
```

Start `MyApp.AgentRuntime` under `MyApp.Application`. It starts the one
embedded Jidoka runtime in this VM. Use `Jidoka.Supervisor` as the child when
the host has no code declarations. Both child forms support installation of
runtime-defined Agents. On a version that requires runtime installation for
code-defined Agents, register the module as a trusted catalog entry and
install a definition that refers to it after startup. Keep standalone
autostart disabled when the Phoenix host owns the runtime child.

Jidoka uses the declared Agent's catalog manifest for its module and schema.
Register Action, Flow, and Plugin references that the manifest does not
include. Check when the host loads catalog entries. If it loads them during
dependency compilation, supply schema entries available at that stage.

Put host services that Jidoka uses first, then the Jidoka child, any host
schedules, and the Phoenix endpoint. Use `:rest_for_one` where a dependency
restart must restart its consumers. Check the restart behavior you select.
Mount Jidoka UI or Admin routes when the app needs them. Use the host's
authorization for those routes.

## Make the boundary explicit

Apply the host's access rules at the Phoenix boundary. Validate request
fields, then build a typed [Signal](signals.md) with a host-selected type and
source. Use a stable Signal ID for retries of the same request. Scope request
IDs to the caller or business record. Get credentials and grants from
trusted host code. Give the Agent the typed data it needs for its Action
or Flow. If requests can reuse IDs, apply the
[request claim](#handle-concurrent-retries) before submitting the Signal.

Use JidokaLink for Jidoka operations that the installed version exposes.
Use published operations with a trusted caller context when the caller needs
grant checks. Authorize in Phoenix before a controller or LiveView uses the
in-process facade. For example, `JidokaLink.agents({:list_runs, id, opts})`
and `JidokaLink.agents({:subscribe_runs, id})` read and subscribe to saved
runs in versions that provide these operations. Link lists run summaries.
Use `Jidoka.Runtime.headless_outcome/2` to read the saved output. Use
`Jidoka.Runtime.get_session/1` to read a Session or its stored input.
Subscribe in the connected LiveView, then read the list. Read again after
a save notification. Reestablish the subscription after reconnect or a
PubSub restart that the subscriber survives.

Use the documented runtime entry point for a domain Signal when Link has no
equivalent operation. When the host manages the Session, check
`Jidoka.Runtime.run_turn/4` and `get_session/1`. For standalone Turns on
versions with headless execution, use `run_headless/3` for a synchronous
outcome or `start_headless/3` for a background receipt. Read the saved outcome
and status separately after an accepted receipt.

Check the selected path's reply and Session contract. The embedded runtime
can require a string in the request Signal's `data.input` and in the reply
Signal's `data.output` even for deterministic Actions. Keep typed fields
for the Action and put the text that the Session needs in `input`.

```elixir
defmodule MyApp.TicketSubmitted do
  alias Jido.Joi

  use Jido.Signal,
    type: "ticket.submitted",
    default_source: "/my-app/tickets",
    schema: Joi.object(%{category: Joi.enum(["outage", "question"]), input: Joi.string()})
end

ticket = %{category: "outage", subject: "Search outage"}
data = %{category: ticket.category, input: JSON.encode!(ticket)}
{:ok, signal} = MyApp.TicketSubmitted.new(data, id: "ticket/42")
```

Route `ticket.submitted` to an Action that returns a reply with a string
`output` field, such as `%{output: "urgent"}`. Use `state(:unchanged)` on
the route to preserve Agent state for a reply-only Action. With the tested
headless API, check for `"status" => "completed"` in the saved outcome.
Keep credentials in trusted context.

## Handle concurrent retries

In the tested Jidoka headless API, a local lock can return `{:error, :busy}`
for any request to the same Agent while a Turn runs. After a save,
`run_headless/3` can return the original result for the same Agent and
Signal ID even when the request input changes.

Use a unique key in the host store to claim the Agent and Signal ID and
save the normalized request before you submit it. A retry must read and
compare the winning claim. Return a conflict, such as HTTP 409, if the
input differs. For matching input, return the published result if present.
If work is active, use the host's pending or retry response. When the
runtime saved the outcome before the host published it, allow matching
input to finish publication. For an older run without a claim, verify
the saved input before you repair its publication.

Make publication idempotent with a conditional write or a unique receipt.
Commit the receipt and any local domain writes in one transaction. Apply
the same input check before submitting work with a `:result` callback,
because replay can call it again.

Test through Phoenix with two requests on the same Signal ID. Hold the
first request during execution, then hold it after the outcome saves and
before publication. In each case, try matching and different input.
Also let both requests reach the claim together. Check both HTTP
responses, one executed Turn, and one publication.

## Define ownership and storage

| Data | Owner and check |
| --- | --- |
| Definition declared in code | The host supplies a stable ID and `use Jido.Agent` module through `agents/0` when supported. Jidoka records revisions at startup. Test a code change with the same ID and existing history. |
| Definition installed at runtime | An authorized operator saves a versioned definition document with Jidoka. Use the supported authoring API, such as the local `JidokaLink.agents({:create_document, document})` operation. Resolve executable references through the trusted catalog. See [stored definitions](author.md#check-a-stored-definition). |
| Agent working state | The Agent state schema owns data needed for later Turns. Verify the Jido checkpoint and restore policy for the same Agent ID after activation. |
| Run outcome and trace | Jidoka owns saved Sessions. The checkpoint store uses its configured database, such as PostgreSQL in the server build or SQLite in a desktop build. For a host-managed Session, read by Session ID. For a headless run, read the outcome by Agent ID and Turn ID and use the Session ID for traces. Check the selected storage target before you configure backup and restore. |
| Published business results | The Phoenix host owns its domain records and publication rules. If a saved Turn calls a host `:result` callback, make the callback idempotent. Replay can rerun the callback for a saved outcome. |

## Verify the host path

1. Start with a migrated empty database. Send an invalid request and an
   unauthorized request. Then submit a valid request and confirm the saved
   outcome through the operator read path. If state validation fails, check
   the Turn status, the earlier state, and whether the runtime saved a
   failure record.
2. Upgrade a database from the previous deployed version. Seed records before
   the upgrade and read them afterward. Run the host and Jidoka migrations
   again to check restart safety. Use the deployment database engine for
   this test.
3. Stop and restart the supervised runtime with the same storage and Agent
   IDs. Read the old run and submit a new one. Verify both definition forms
   when the app supports both. Retry the same Signal ID and check the saved
   result and any effects. Check access to private runs after an operator
   reconnects.

Use isolated databases and local fixtures for these checks. Report the
dependency revisions, commands, results, and remaining limits.
