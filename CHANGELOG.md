# Changelog

## 0.0.1

- Init
- Together and for-each groups run side by side as branches, joined by a count or all, with a failure rule, a window of branches at once and limits on items, steps and branches; waits, retries and cancel reach inside them.
- A group's modes, join rules and failure rules are plugins; a group's rules take their defaults from the workflow and the app.
- A loop at its cap can take the next pipe instead of failing the run.
- An ended run's Durable records are deleted; no engine job outlives Oban's Lifeline.
- A failed group can run again, then fall back: its failure pipe, carry on, stop, or ask a person; fallbacks are plugins.
- A group can sit inside a group.
- A run, a group and a step can have a time limit, or none; a long step can work in checkpointed calls.
- A for-each whose steps never wait runs its items in chunks of 50.
- A workflow opens in the builder at `/admin/dashboard/automation/workflows/:id/edit` (the "Open in the builder" row action): its groups, steps and pipes are edited on the builder's canvas, saved after each change, with #33's rules and the draft's problems on their steps and pipes.
- The builder's library lists every step type under its family (Triggers, AI, Logic, Actions, People and checks), the families being plugins on `automation:step_families`; steps, groups and pipes are drawn as the design draws them.
- The builder's forms (#33): rename a step or a group, move a step, add a condition and a pipe, add a loop with its cap; each is a gervaz form whose Ash validations say #33's errors, and its change goes into the draft as one undo step.
- The Step tab of the builder: Setup, a gervaz form drawn from the step type's own settings, and Guard (what the level means for the step, its timeout and tries), both saved as you type; Rename, Move to another group and Remove the step (asked first).
- The Group tab of the builder: how its steps run and its rules for the whole group (failure rule, join, retry and then, at most at once, items, time limit), every choice from the group-rule plugins and saved as you type, what an empty rule inherits, and the pipes that leave it, a loop's cap changed in place.
- The Publish tab of the builder (and its Versions drawer): the real checks of the draft, whether a run is in flight, the Publish form (what changed), and every version with Roll back, which asks why and makes the old version live again as a new one and the draft.
- The latest run is drawn over the builder's canvas as it moves (dots on steps, the live link, the run log line), followed on the site's run topics; "Hide the latest run" hides it.
- The builder's forms and rail tabs say #33's sentences as toasts ("The step is called … now.", "The pipe … was added to the draft.", "v2 is live. New runs use it."), and a toolbar's form closes its window once its change is made.
- The trigger is its own part on the builder's canvas, first in the first group and never a step: the library's Triggers (Schedule, Webhook, CMS event, Chat message, Signal, By hand) set how the workflow starts at once, and choosing it sets up what it starts on, saved as you type.
- The builder's address names the chosen step and group as #33 does: `?step=fetch`, `?group=collect`.
- The builder is drawn as the design draws it: a library 292 px wide whose tiles keep their whole name, amber loop pipes (green, red and grey for the rest), and forms in the design's window, 620 px wide with 20 px corners, in the middle of the page.
- On a phone the workflow builder says it needs a wide screen, and what a phone can do instead (#78).
- A run's time limit is an Automation setting (Automation's Settings page, Limits: one day unless set, 0 for none), which a site may change for itself and a workflow's own limit overrides (set in the builder beside its trigger); the order is the workflow, the site's setting, the app config, one day. "Count time spent waiting for a person" (off unless set) decides whether a person's card counts: off, the card keeps its own expiry and the run's limit moves by the time it waited.
- The Logs chip of a step: what it did in its latest runs, newest first, streamed ten at a time, with how many finished well and its usual time.
- A run has a number in its site, counted from 1 ("Run #48,214"), a shown state in #29's words (running, waits for a person, failed, finished well, finished and asked a person, stopped, sandbox) and who started it as one phrase ("you, by hand", "the schedule", "a CMS event"); every page says them through `MishkaAutomationWeb.Run.Words`.
- A run's journal and each step's log are rows (`MishkaAutomation.RunEvent`): only the engine writes them, through `MishkaAutomation.Journal.write/3`, a viewer of the project reads them in the order written, and each line is broadcast on `automation:run_event:<run_id>`.
- Every workflow page follows its topics through `MishkaAutomation.Topics` (#76's names), hides what is AI-only behind `MishkaAutomation.Features.on?/1` (all off), draws a run's progress with `Components.run_segments/1` and its lane with `Components.lane/1`, and pauses, archives and restores a workflow through `MishkaAutomationWeb.Workflow.Actions`, as the Workflows page does.
- Every workflow page has its address, its menu entry and its gate: One workflow (`/automation/workflows/:id`), Runs and One run (`/automation/runs`, `/automation/runs/:id`), Decisions, Templates, One step type (`/automation/library/steps/:key`) and Settings, each with its head and trail as the design draws them; Runs and Templates sit under Workflows, Decisions and Settings under Automation, and new areas (`…:run`, `…:decision`, `…:template`, `…:library`, `…:settings`) gate them. A record that is not there says so with the way back, and another extension adds a tab to One workflow on `admin:page:parts`.
- A site's Automation can be switched off with a reason ("Automation is on" on the Settings page): nothing starts on that site, by hand, by a trigger or by another extension, until it is on again; runs that are going finish, and the other sites are not touched.
- A site's limits are kept in the core's settings and read by the engine for that site: longest run, whether waiting for a person counts, items in one loop (taken when a workflow is published) and how many days the journal is kept; another extension adds its own row on `automation:settings:limits`. A published draft keeps only the limits a person typed.
- A run's journal and its steps' logs are trimmed every night after the site's days; the runs stay.
- The Settings page (#31): its parts are plugins on `admin:page:parts` (`automation.settings`, `:section`), the chosen one in the address; "Settings for" picks the site the whole admin shows; the switch asks why and shows a rose band with who and why; the Limits part is edited in place and saved together, with "Changes not saved", Discard, "Back to the defaults", and a save made elsewhere announced instead of written over.
