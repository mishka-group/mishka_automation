# 2026-12-02: workflow pages, Track E (Triggers, #15)

Branch `feat/wf-e-triggers`. Read `docs/agents/admin-pages.md`, then the Track 0, X and H handoffs;
this file lists what Track E added and how it plugs in.

## The builder's trigger and the live rows

| | Where it lives | Who changes it | When it acts |
|---|---|---|---|
| The builder's trigger card | the draft's `trigger` (and each version's definition) | the builder only | never by itself: it is the design |
| The builder's row | `MishkaAutomation.Trigger` with `from_draft: true` | `:publish` and `:restore` copy the card onto it (`Changes.SyncTriggers` → `Triggers.sync/1`) | at once, while it is on |
| Other rows | `MishkaAutomation.Trigger`, `from_draft: false` | the Triggers tab (add, edit, switch, remove with Undo) | at once, while on |

- The card stays the design-time source of truth: a publish makes the builder's row follow it (type
  and settings), and keeps the row's switch, secret and last time. The tab edits that row only
  through "Edit in the builder"; it can switch it off (no publish needed) and cannot remove it.
- When the draft's card differs from the builder's row, the row's card says "The builder holds a
  change to this trigger. It applies when the workflow is published." (`Triggers.card_changed?/2`).
- A draft never published has no rows from the builder yet: the tab shows its card dashed ("It
  starts firing once the workflow is published."). Rows added to a draft fire nothing until it is
  active (`StartRun` refuses a draft outside the sandbox).
- A card of a type that is not installed (chat while `Features.on?(:chat)` is off) hides the row.
- `Workflow.trigger` / `trigger_kind` still read the live version's (or the draft's) card, which is
  what the builder's row holds after a publish.

## What fires, and how

| Kind | Fired by | Signal id |
|---|---|---|
| schedule | AshOban `Trigger :tick`, every minute over every site (`:engine_read`, partial index on due `next_at`); `Changes.Tick` applies `missed` (`once`, `skip`, `each`); a workflow not active only moves `next_at` and writes no signal | `<trigger id>:<due time>` (a retried job starts nothing twice) |
| webhook | `MishkaAutomationWeb.Triggers.WebhookController`, `POST /webhooks/automation/:id/:token` (`routes(:api)`) → `Trigger :hear` | `x-mishka-event-id`, else body `id`, else `<timestamp>:<signature>` |
| event | `Triggers.Listeners.*` (one installer plugin per heard event of `Triggers.Events.core/0`) → `Triggers.heard/3` → one `:hear` job per listening row whose `only_when` holds | `<key>:<record id>:<updated_at>` |
| signal | `MishkaAutomation.signal(site_id, name, payload, event_id:)` → `:hear` jobs | the caller's `event_id` |

Every one goes through `MishkaAutomation.Triggers.fire/2`: trigger on, site switch on
(`MishkaAutomation.Switch`), workflow active, not a repeat within the site's `dedupe_hours`, under
`per_minute`, not already running, someone to run as (the workflow's owner, else who added the
trigger). Then `MishkaAutomation.start_run` only, as that person, with context
`automation_trigger: %{started_by:, label:}` (`Changes.PutTriggerStart`, a global change on `Run`
via `Fragments.RunTriggerStart`, sets `started_by_kind` and `started_by_label`). Each incoming event
is one `MishkaAutomation.Signal` (`started`, `repeated`, `already_running`, `skipped`, `refused`,
`failed`, with a note), broadcast on `automation:signal:<site>:created`, trimmed nightly after
`signal_days`.

Webhook verification: `hmac_sha256` (headers `x-mishka-timestamp`, `x-mishka-signature:
sha256=<hex HMAC-SHA256 of "<timestamp>.<raw body>">`, five-minute window), `address` (the whole
secret is the last path part), `none` (only when the site's "A webhook must be signed" is off).
The secret is made on `:add`, sealed with the endpoint's key (`Triggers.Secret`), handed back once
in the record's `:secret` metadata, and shown once on the tab; pages show `secret_hint` only.

## Plugin points

| Event | What | Default set |
|---|---|---|
| `automation:trigger_types` | a `MishkaAutomation.TriggerType` module (`MishkaAutomation.Plugins`, kind `:trigger_types`; contract `PluginCase, kind: :trigger_types`) | manual, schedule, webhook, event, signal |
| `automation:trigger_events` | a CMS event a trigger may start on (`%{key, label, heard}`); the extension's own hook calls `Triggers.heard/3` | a post published, a comment made, a document version published, a file uploaded |
| `admin:page:parts` | `MishkaAutomationWeb.Triggers.Parts`: `automation.workflow` `:tab` `triggers` order 40; `automation.settings` `:section` `triggers` order 30 | |

## Settings

`MishkaAutomation.Triggers.Defaults` (`automation.triggers.*`): `timezone`, `missed`, `signed`,
`dedupe_hours` (1–168), `per_minute` (1–6000), `signal_days` (1–365); form
`MishkaAutomation.Settings.TriggerDefaultsForm`.

## For the integrator

- [ ] **Track C's page** (`workflows/show.ex`) must hand the shown tab every message it does not
      handle, as the Settings page does: replace its last `handle_info(_message, socket)` with
      `send_update(tab, id: "workflow-tab-" <> key, heard: message)` (this branch's stub has the
      clause). The tab's gervaz form (`{:form_saved, ...}`), its Undo (`{:toast_undo,
      %{trigger_back: id}}`, a map so C's `{action, ids}` clause leaves it) and
      `automation:trigger:<id>` broadcasts reach it that way.
- [ ] `# host:` the host endpoint's `Plug.Parsers` needs `body_reader: {MishkaCmsCore.Runtime.Plugs.RawBody,
      :read_body, []}` (host PR #102); without it a JSON webhook is answered 400 and the log says so.
- [ ] `routes.ex` gained `routes(:api)` (the webhook), the one route this track owns.
- [ ] Time zones: no time zone database is configured in the host or the core, so only UTC is
      offered and read (`WorkflowParts.timezone_options/0`, `Triggers.Clock`). Adding `tz` (or
      `tzdata`) and `config :elixir, :time_zone_database` turns the others on with no code change.

## Checks

- `MIX_TEST_PARTITION=_wfe mix ci` green on the branch, rebased on the shared branch with A and D in.
- Tests: `test/mishka_automation/triggers/{trigger,fire}_test.exs`,
  `test/mishka_automation_web/triggers/{webhook,tab,settings_part,parts}_test.exs`, the
  `:trigger_types` contract in `plugin_contracts_test.exs`.
- Chrome on port 4021 (`mishka_cms_automation_wfe`, host endpoint given the raw-body reader
  locally), as master and as `admin@site-a.test`: the builder's row and "By hand"; Add a trigger
  (a four-field cron refused under its field, "Every minute" saved); it fired at the next minute
  (run #1, `started_by: schedule`, "last: now" live); switched off, nothing more started; a webhook
  added with its secret shown once; `curl` signed (202, run #2), wrong signature (401, refused),
  the same event id again (200, repeated), wrong address (404); a real `:publish` of a blog post
  started "Share a published post" with the post as input; Send a test (sandbox run, "Follow it");
  Settings → Triggers: counts per kind, the log live, Hold counted one, Follow again showed it,
  a line's drawer, Defaults refused 500 hours and saved 48 for the chosen site; a site-a admin
  sees only site-a's workflows and signals, and localhost's workflow is "not here". Console and
  server log clean. Screenshots `scratchpad/screens/wfe-*.jpg`.

## Not done, or open

- [ ] Tile counts are one count per kind (5 queries), not one grouped read.
- [ ] A CMS event that matches no trigger stores no signal ("no trigger matched" is not logged):
      every CMS write would fill the log.
- [ ] Two CMS events of one workflow arriving in the same instant can both start a run: "already
      running" is checked before the start, not under a lock.
- [ ] The trigger form closes on Escape without "Discard your changes?" (it is the tab's own
      window, since C's page does not lend a tab its `Windows`); Escape on an open native select
      also closes it.
- [ ] Chat triggers stay hidden (AI); the "Connection" chip and "A signal" from a connected service
      wait for Track I's connections.
