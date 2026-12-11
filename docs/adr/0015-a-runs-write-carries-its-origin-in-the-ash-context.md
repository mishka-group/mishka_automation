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
- A hop refused for depth stores no signal: the tap reads no trigger, so the Triggers page does not
  show it; the telemetry event and the log line do (FRICTION).
- An origin does not cross HTTP: a step that calls the site's own webhook or API starts a new chain
  at depth 0, and no Audit rule warns about it yet (`TODO.md`).
- A step type that writes through Ash without `Origin.opts/2` starts its own workflow again up to
  the depth only, never for ever: the depth still stops the chain once the run's next event carries
  an origin. A write that carries none is a person's to the guard.
- Tests: `test/mishka_automation/triggers/loop_guard_test.exs` (with the test step type
  `test/support/touch_page.ex`), and mishka_cms_core's `test/mishka_cms_core/plugin_hooks_test.exs`.
