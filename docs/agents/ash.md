# The Ash ecosystem: what Mishka Automation uses, and why not yet

Hard rules 23 and 24. Read the newest docs before designing: hexdocs for each package at the
version in `mix.lock` (and the newest one), its CHANGELOG, and the Ash blog
(<https://ash-hq.org/blog>). The local copies are in `deps/<pkg>/documentation`.

Which Ash library exists for what, and how to choose one: [ecosystem.md](../ecosystem.md).

Checked 2026-11-30 with Ash 3.38.1 (temporal decision re-checked 2026-12-12, Ash 3.41.0; 3.40.1 to 3.42.0 read 2026-12-15), AshPostgres 2.16.0, AshOban 0.10.3, AshPaperTrail 0.8.1.

## Always

- **Multi-tenant:** every resource is a site row, `multitenancy do strategy :attribute; attribute
  :site_id; global? false end`, read and written only through Ash with the tenant.
- **Versioned:** a workflow's published history is our own `Version` rows (a run is pinned to
  one, ADR 0004).
- **Event-based:** every change is broadcast (`Ash.Notifier.PubSub`) and fires a mishka_installer
  event (`PluginHook`); a resource reacting to another's action is a signal (below).

## Signals (Ash 3.36+)

`deps/ash/documentation/topics/resources/signals.md`, `dsls/DSL-Ash.Signals.md`, and the blog
post <https://ash-hq.org/blog/introducing-signals/>.

- A signal module (`use Ash.Signals`, `signals do signal :name do argument … end end`) is the
  contract. The emitting action declares `emit Module, :name, fields: [...]`; the listening
  resource declares `signals_in do from Module do on :name, :action, opts end end`.
- Inline delivery (the default) runs the listener as a nested action in the emitter's
  transaction: a failing listener rolls the emitter back. `delivery: {AshOban.Signals, queue: …}`
  inserts a job in the same transaction that runs after commit and retries.
- Listeners run as the emitter's actor and tenant, so policies apply. Compile-time checks catch an
  unknown signal or field. `Ash.Signals.Test.assert_emits_signal/4` in tests.
- Fire and forget: when the caller needs a result back, call the other resource directly.
- A resource reacting to another resource's action is a signal, never an `after_action` hook that
  calls the other domain. A notifier is only for at-most-once effects after commit (PubSub). Another
  extension still extends us through mishka_installer events, never through our signals.

**Where we use it** (`MishkaAutomation.Engine.Signals`, done 2026-11-30):

| Signal | Emitted by | Listened by |
|---|---|---|
| `:wait_ended` (run, step, visit, payload) | `Wait :answer`, `Wait :expire` (`Changes.EmitWaitEnded`, dynamic, it computes the payload) | `Run :wake`, inline, `get_by: [id: :run_id]` |
| `:run_cancelled` (run) | `Run :cancel` | `Wait :close`, inline, on `read_action: :open_of_run` |
| `:wait_ended` (as above, payload `%{"gate_id" => …}`) | `StepRun :close_gate` (`Changes.WakeJoin`), unless cancelled | `Run :wake`, inline |
| `:branch_wait_ended` (branch, step, visit, payload) | `Wait :answer`, `Wait :expire` for a wait with a branch (`Changes.EmitWaitEnded`) | `Branch :wake`, inline, `get_by: [id: :branch_id]` |
| `:inner_gate_closed` (branch, step, visit, payload) | `StepRun :close_gate` of a gate a branch opened (`Changes.WakeJoin`) | `Branch :wake` on `:waiting_one`, inline (a skipped parent matches no row) |
| `:gate_closed` (gate), going down | `StepRun :close_gate` | `StepRun :cancel_gate` on `:open_gates_under`, **after commit** (`AshOban.Signals`) |
| `:branch_ended` (gate, ok, failed) | `Branch :finish` (`Changes.EmitBranchEnded`, after `Changes.LockGate` took the gate's row lock) | `StepRun :count_branch`, inline, `get_by: [id: :gate_id]` |
| `:slot_freed` (gate) | `StepRun :count_branch` when the gate stays open (`Changes.CloseGate`) | `Branch :release`, inline, on `read_action: :next_pending` |
| `:gate_closed` (gate) | `StepRun :close_gate`, `StepRun :cancel_gate` | `Branch :skip` on `:open_of_gate` and `StepRun :skip` on `:open_in_gate`, inline; `Wait :close` on `:open_of_gate`, **after commit** (`AshOban.Signals`) |
| `:run_cancelled` (run) | `Run :cancel` | also `StepRun :cancel_gate` on `:open_gates_of_run`, **after commit** (`AshOban.Signals`) |

**Lock order (ADR 0005, 0006):** a transaction locks at most one gate, and first; then that
gate's branch rows; then one row above (the run, or a parent branch). A listener that would go
the other way is delivered after commit by `AshOban.Signals`.

The listeners' policies are `signal_in/2` (for the action and the read that selects the records),
so no person can run them by hand. Both are inline: a listener that refuses rolls the emitter back.
A slow listener, or one an agent should hear later, uses `delivery: {AshOban.Signals, queue:
:automation}` (a job after commit, retried); the emitter does not change.

Not a signal: `Changes.Publish` makes a `Version` and needs its id back (a direct call);
`EnqueueAdvance` queues the run's own AshOban trigger.

## AshOban triggers on site rows

A trigger's scheduler runs with no tenant (`list_tenants` defaults to `[nil]`), so on a
`global? false` resource it fails with "require a tenant". Ours (`Wait :expire`, `Run :advance`)
read through an `:engine_read` action (`multitenancy :allow_global`, keyset pagination) with
`use_tenant_from_record? true`: one query over every site per tick, and each job carries its row's
site, so the worker's read and action run in that site. Only AshOban's private context passes
`:engine_read`'s policy. Not `list_tenants`: a function returning every site id is a query per
site per tick, most of them empty, and one returning only sites with due rows is the same query
run twice (`deps/ash_oban/lib/transformers/define_schedulers.ex`, `AshOban.build_trigger/3`).

## Temporal resources (Ash, experimental)

`deps/ash/documentation/topics/advanced/temporal-resources.md`, the AshPostgres guide
`temporal-resources`, and <https://ash-hq.org/blog/introducing-temporal-resources/>.

- `temporal do strategy :context; attribute :valid_at end` on a resource whose period attribute
  is an `Ash.Type.Range` over `:utc_datetime_usec`. `as_of:` on reads, writes, loads, aggregates
  and calculations, passed like `tenant`; `now()` is anchored to it. A write `as_of` a future
  time schedules a change with no job.
- AshPaperTrail `mode :temporal_inline` keeps who changed what on the temporal rows.
- The blog's comparison: of paper trail, event-driven, event sourcing, AshEvents and temporal
  resources, only temporal resources answer "the state at a past time" in ordinary queries and
  take changes dated in the future, with the current state still in tables and ordinary app code.

They are our first choice for "the state at a past time" and "a change that takes effect later",
before AshPaperTrail, AshEvents or event sourcing.

**Requirements and limits:** AshPostgres on **PostgreSQL 18+** (`PRIMARY KEY (id, valid_at
WITHOUT OVERLAPS)`, `PERIOD` foreign keys with no `ON DELETE` / `ON UPDATE`), concurrent writes
retried up to 25 times then `AshPostgres.Temporal.WriteConflict`, one point in time per read,
custom changes and validations marked temporal-safe, manual actions not handled.

**Decision (2026-12-12): PostgreSQL 18+ is required, so temporal resources may be used.** The
CMS, its demo, the shared CI (`postgres:18`, pinned in `.github/workflows/ci.yml`) and local
development run PostgreSQL 18.

- A temporal read is one instant, never "all of history" (the guide's limits). A workflow's
  published history is a list a person pages through, compares and restores from, so it stays its
  `Version` rows; a run stays pinned to one (ADR 0004). AshPaperTrail stays where the core and
  the other extensions use it.
- Where temporal resources fit, first: project membership (who held which role when, for an
  audit of a past decision), workflow settings changed ahead of time (a level or a budget from a
  date), and the workflow row itself (its state as of a past run).
- Every change, validation and preparation on a temporal resource declares `temporal_safe?/1`;
  `PERIOD` foreign keys take no `on_delete`, so cascades are written as Ash changes.

## Ash 3.42.0 (read 2026-12-15, from 3.40.1)

- **Keysets only on keyset pages** (3.42, `show_keysets_for_all_actions?` is false): a read page
  carries `__metadata__.keyset` on its rows only when the page was asked by keyset (`after`,
  `before`), or when the action is keyset-only. Our two readers of a keyset
  (`MishkaAutomationWeb.Control.Page.log/5`, `MishkaAutomationWeb.Control.Receipts.page/4`) read
  actions declared `pagination keyset?: true` alone (`:log`, `:master_log`, the receipts), so
  their first page is a keyset page and keeps its keysets. A read that offers both `offset?` and
  `keyset?` (`ConnectionChange`, `HubRule`, `HubMcp`) is read by limit or offset and nothing
  reads its keyset; a page that needs "load older" from one asks it by keyset from its first read.
- **Security fixes** (runtime filter checks, `update_many`, calculations that authorize, atomic
  bulk destroy): taken as they are; the tenant and policy tests of this suite run on them.
- **Not used yet:** loading through aggregates (3.41), `Ash.Filter.reduce/3` (3.41), the
  `encrypted` and `hmac` types (3.41; a connection's secret is sealed with the endpoint's `secret_key_base`),
  `JSON.Encoder` for `Ash.CiString` and `Ash.Union` (3.42).

## Rate limits stay on Hammer

- **The hub's counters are `MishkaCmsCore.Runtime.States.RateLimitState`, not
  `ash_rate_limiter`** (2026-12-18, #188): the open MCPs' five counters
  (`MishkaAutomation.Hub.OpenLimits`) and a key's minute (`MishkaAutomation.Hub.Call.room/2`) run
  at the door, before any Ash action, and count by address, MCP, site and node, where
  `ash_rate_limiter` limits one action per actor. A refused open call counts two against its
  address (`OpenLimits.refused/2`), so probing for tools runs out twice as fast.
- **A key's bad sign-ins are counted at the door too** (2026-12-18, ADR 0034): `Hub.Auth` counts
  only failures, ten a minute by address, and lets a good key through from a slowed address. It
  also counts what never reaches an Ash action (no header, a malformed one, an unknown shape, the
  OAuth JWT way). `ash_rate_limiter` hits on every run before the action, so at ten a minute it
  would stop every agent, and it would lock a good key out behind a shared address. The keys
  themselves are AshAuthentication's `api_key` strategy on `HubClient`; never mount its `ApiKey.Plug`.

## Knowledge's tables, answered from running code (#229, 2026-12-20)

Ash 3.42.1, AshPostgres 2.16.0, Postgres 18.7, pgvector 0.8.7 locally and 1.0.0 on CI
(`pgvector/pgvector:1.0.0-pg18`). Stage 0's spike answered them; since #236 each line is held by
the real tables' tests: `KnowledgePiece`'s (#231, `index_test.exs`) and `KnowledgeVector`'s
(`test/mishka_automation/knowledge/vector_test.exs`).

- **Hash partitions by site are generated.** `create_table_options "PARTITION BY HASH (site_id)"`
  and one `custom_statements` entry with a `DO` loop that makes the partitions; the generator
  writes the table, its indexes on the parent, then the statements, and Postgres puts every
  index on each partition. A `site_id` filter reads one partition.
- **The primary key is (`id`, `site_id`)**: Postgres requires every unique key of a partitioned
  table to hold the partition key, so the `site` belongs_to is `primary_key? true`. Ash then
  wants `site_id` before the tenant is written, so the create carries
  `MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant`.
- **The `site` key is `reference :site, ignore?: true`.** When the sites table comes later in
  the same migration (a test's one `setup` migration), the generator adds the foreign key as a
  later `modify`, and Postgres refuses to alter a partition key ("cannot alter column site_id
  because it is part of the partition key"). The rows go with a parent that has the site's key
  and cascades: a piece with its item (#231).
- **Identities hold, but AshPostgres cannot name a taken key or upsert.** Postgres reports a
  taken key under the partition's own index (`<table>_p3_site_id_heading_idx`), which
  `unique_index_names` (exact strings only) cannot match, so it is an unknown error; and every
  upsert returns `xmax`, which Postgres refuses on a partitioned table ("cannot retrieve a system
  column in this context"; `repo.include_upsert_action?/0` would turn it off for the whole host
  repo). So the system writes pieces and vectors by reading the hashes first and inserting,
  updating and deleting what changed (#231), never by upsert, and no person's input meets an
  identity there. `vector_test.exs` pins the taken key, so an AshPostgres fix shows.
- **A `vector` column with no size** is `attribute :embedding, :vector` (no `dimensions`
  constraint). The repo needs `types:` with `AshPostgres.Extensions.Vector`
  (`MishkaAutomation.Test.PostgrexTypes`; the host's `MishkaCms.PostgrexTypes`).
- **A partial `halfvec` HNSW index per size** is a `custom_indexes` entry:
  `index ["(embedding::halfvec(1024)) halfvec_cosine_ops"], using: "hnsw", where: "dimensions = 1024", all_tenants?: true`.
  A query uses it only when it names the same expression: `ORDER BY (embedding::halfvec(N)) <=>
  ($1::vector::halfvec(N))` with `dimensions = N`; the parameter goes through `::vector`, since
  Postgrex has no `halfvec` type. An Ash calculation of that fragment
  (`KnowledgeVector.distance/1`) sends `embedding::vector::halfvec(N)`, which the index still
  matches (`vector_test.exs` pins it). A filter by `exists(piece, ...)` and a tenant alone do not
  prune the partitions: name `site_id` in the filter, or Postgres probes all eight. At 10,000
  pieces under a reader's filter the planner sorts exactly; it takes the index for a large site.
- **The weighted `tsvector` is a plain column the database keeps.** AshPostgres writes no
  generated column, so the generator writes `search tsvector` and its GIN index
  (`index [:search], using: "gin", all_tenants?: true`), and two custom statements add a
  `BEFORE INSERT OR UPDATE` trigger that weighs the heading path `A` and the text `D` in the
  row's own config. A bulk create writes it too. Postgrex has no `tsquery` type either: a query
  passes text to `to_tsquery(config, ?)`, never a `?::tsquery` parameter.
- **pgvector is installed through the host's repo**: Automation declares
  `postgres_extensions: [MishkaAutomation.Knowledge.Pgvector]` in its application env, and the
  host's `installed_extensions/0` is `BootHandler.postgres_extensions(["ash-functions", "citext"])`
  (mishka_cms_core). A server without pgvector stops the migration with one sentence.
- **`ReqLLM.embed/3` with `return_usage: true`** answers `%{embedding: [[float]], usage: %{input_tokens, total_cost, ...}}`;
  the cost of a small batch rounds to `0.0`, so an embedder works its cost out from the tokens and
  llm_db's `cost.input` (dollars per million tokens), and the size from
  `capabilities.embeddings.default_dimensions`.

## Still to check before we write our own

- **AshStateMachine** (0.3.1, 2026-12-12): **used on `Workflow`.** Its `state_machine` block is
  the one table of which action moves a workflow from which state to which; actions call
  `transition_state/1` (or `AshStateMachine.transition_state/2` in `Publish` and `Unarchive`).
  A refused move is `AshStateMachine.Errors.NoMatchingTransition`, whose message is for a
  developer: pages say it through `MishkaAutomation.Workflow.States.message/1`. `Run` and `Wait`
  stay without it (#166, decided 2026-12-23): `transition_state/1` checks the record as it was read
  unless the action is atomic, and these actions have hooks, so they are not. What makes their
  moves safe is `change filter(expr(state ...))`, which the database checks in the same `UPDATE`.
  A new move of either gets that filter, and a test that moves one read record twice.
- **AshEvents** against our PubSub plus mishka_installer events.
- **AshArchival** (2.0.5): **used on `Workflow`** (2026-12-28, ADR 0058), `KnowledgeNote`, `HubRule` and
  the hub's MCPs. It makes a destroy an archive: the action writes `archived_at` and the row stays.
  What to know before the next one:
  - Every destroy not in `exclude_destroy_actions` becomes soft. Name each real delete there, a sweep's too.
  - Every read not in `exclude_read_actions` leaves the archived rows out, in `for_read`, so no later
    filter brings them back. Relationships load through the primary read: exclude it when a run or a
    card must still name an archived row, and give the archived ones a read of their own.
  - A soft destroy answers the row only with `return_destroyed?: true` (`MishkaAutomation.Scope.archive/3`,
    and `default_options` on a code interface).
  - AshStateMachine moves nothing on a destroy: set the state with `set_attribute`, refuse a second
    archive with a validation, and hold it in the `UPDATE` with `change filter(expr(is_nil(archived_at)))`.
  - A resource's own `changes` run on creates and updates only. Name in the archive what it needs, such as
    `GuardedStruct.AshResource.Change`, which trims its reason.
  - It broadcasts `destroyed` and fires no `after_save`.
  - Beside a state column, a check constraint holds the two together.
  - The class of a tool comes from the action's `soft?` (`MishkaAutomation.Tools`), never from the resource.
