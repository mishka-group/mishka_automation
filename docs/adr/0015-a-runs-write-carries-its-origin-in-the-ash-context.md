# 15. A run's write carries its origin in the Ash context

Issue #147 (2026-12-11). The core part is a commit on mishka_cms_core's `feat/automation-work`
branch: `PluginHook` and `PluginBeforeHook` put `origin` in every event's `meta`.

## Why

A workflow that listens on a post being updated and whose step updates the post started itself
again, for ever: the run acts as its owner, a real person, so the core saw the run's edit and the
person's as the same. Nothing looked at where an event came from. The signal depth counted signal
hops only, and an event in the middle of a chain reset it to 0. Dedupe could not help (each save
moves `updated_at`), the per-minute limit only slowed the loop, and held runs waited and went on.

## The decision

1. **The origin is `%{workflow_id:, run_id:, depth:}`** (`MishkaAutomation.Engine.Origin`). A run a
   person, a schedule or an outside call started is at depth 0; a run an origin-carrying event or a
   signal started is one deeper. The run keeps it in `signal_depth`, now one counter for events and
   signals.
2. **The carrier is the changeset's context**, `context: %{shared: %{automation_origin: origin}}`,
   which Ash hands on to nested actions. Not the actor: it must stay the person, whose own edit
   starts workflows. Not the process dictionary: a step may write from another process. The engine
   hands every step `:origin` in its context, and `Origin.opts/2` turns it into Ash options.
3. **The core only copies it.** The notifier and the before hook read `:automation_origin` from the
   changeset's context (or its shared context) and put the map in `meta.origin`; the core knows
   nothing of Automation, and any other listener may read it.
4. **Two rules, two places.** The tap checks the depth against `runs.event_depth` (3, a Settings
   row, the `automation:limits` event, a ceiling of 10) from the settings cache, with no query, and
   refuses a hop past it before any trigger is read. `Fire` skips a trigger of the origin's own
   workflow, storing a `skipped` signal with a sentence, unless the trigger chose
   `own_changes: "start"`. Each refused hop emits `[:mishka_cms, :automation_trigger,
   :loop_stopped]` once and writes one warning line.
5. **The Audit warns first.** A step type says what it writes (`writes:` and the optional
   `writes_for/1`, the `<app>:<resource>` of the events its change fires), and `trigger_loop` warns
   on a CMS event start whose resource a step of the workflow writes, and on a signal start a step
   of the same workflow sends.

## Consequences

- A person's edit carries no origin and goes on exactly as before.
- A hop refused for depth stores no signal: the tap reads no trigger. It is counted instead, and the
  Triggers tab says how often today (Amendment, "Refused hops on the Triggers tab").
- An origin crosses HTTP only to the site's own address, signed (Amendments below): its webhook, its
  hub and its API read it. The Audit warns about a call to another address of the site
  (`own_address`).
- A step type that writes through Ash without `Origin.opts/2` starts its own workflow again up to
  the depth only, never for ever: the depth still stops the chain once the run's next event carries
  an origin. A write that carries none is a person's to the guard.
- Tests: `test/mishka_automation/triggers/loop_guard_test.exs` (with the test step type
  `test/support/touch_page.ex`), and mishka_cms_core's `test/mishka_cms_core/plugin_hooks_test.exs`.

## Amendment (2026-12-11, #147): an origin crosses HTTP to the site's own webhook

A "Call a web address" step aimed at the site's own address lost its run's origin, so a workflow
that called its own webhook started a new chain at depth 0 every time, and only the per-minute
limit slowed it.

1. **The step signs, only for the site's own host.** `Origin.own_address?/2` reads the address's
   host the way a request to it is read (`SiteLookupPlug.site_for/1`, the core's site cache, no
   query). When it names the run's own site, the step sends `x-mishka-origin`, a `Phoenix.Token`
   of the origin: HMAC-SHA256 under a key derived from the server's `secret_key_base` and a salt
   with the site's id. No key is stored, so none can leak in plain text, and another site's header
   never checks out here. Any other host gets no header: an origin is the site's own business.
2. **The webhook trusts it only when it checks out.** `Origin.verify/2`, for the trigger's site, at
   most five minutes old. A missing, forged, old or other site's header is ignored and the call
   starts a new chain, as before. A header can only make a run deeper or skip it, never shallower,
   so ignoring a bad one is safe.
3. **The rules are the CMS event's, both in `Fire`.** A trusted origin goes on through `:hear`:
   the run keeps one more depth as `signal_depth`, a run of the same workflow is skipped (a webhook
   has no `own_changes` choice), and a run past `runs.event_depth` is skipped in `Fire` with
   `Origin.too_deep_note/0`. Here the trigger is read already, so the Triggers page shows that
   signal; each refused hop emits `:loop_stopped` once.
4. **The Audit warns on the step.** `own_address` (`Definition.warnings/2`, given the site) warns
   on a "Call a web address" step whose address is the site's own host: the webhook carries the
   chain, but a change made through the site's API or pages starts a new one.

Tests: `test/mishka_automation_web/triggers/own_address_test.exs`.

## Amendment (2026-12-11, #147): refused hops on the Triggers tab

A hop the tap refused for its depth showed only in telemetry and the log. The tap must stay a map
read with no query, so it now does one more thing: `Triggers.DeepStops.count/2` bumps an ETS
counter per site and event, with the last time (two ETS writes, no message, no query). A server
takes the counters every minute (`:ets.take`, so a counter is written once, whatever the node)
and writes them in one batch per site: one read of the site's live event triggers, then each one
on a counted event gets `Trigger :deep_stopped`, which adds to the day's `deep_stops` or starts a
new UTC day. The Triggers tab says "Stopped N times today: the chain was deeper than the site
allows", with the last time. Counted per event, not per trigger: "Only when" is not read for a
refused hop. A node that stops writes its counters first (ADR 0086), one that crashes loses them;
the telemetry event and the log line still say each hop.

Tests: `test/mishka_automation/triggers/loop_guard_test.exs`,
`test/mishka_automation_web/triggers/tab_test.exs`.

## Amendment (2026-12-23, #147): the site's API reads the origin too

A change a run made through the site's own API fired its CMS event as a person's edit, so a loop
through the API was seen by nothing but the starts-a-minute limit.

1. **One plugin, no change in the core.** `MishkaAutomation.Hooks.ApiOrigin` listens on
   `"api:request:after_tenant_resolve"`, which every JSON:API and GraphQL request fires once its site
   is known. A header that checks out for that site puts the origin in the request's shared Ash
   context, which both libraries hand to every action, so the event's `meta` names the run as it does
   for a step's own write. The rules after that are the ones above.
2. **The Audit warns only where the chain is lost** (`Origin.keeps_chain?/1`): an address of the site
   that is not its webhook, hub or API.
3. **Code inside a step hands the origin on.** `API.start_run/5` and `API.signal/4` take
   `origin: context.origin`, and `Run :start` holds to the loop rules whenever its context names a run,
   not only when the hub started it.
4. **What stays unseen:** a call that comes back through another server. The header is for the site's
   own host alone, and a redirect to another host drops it.
