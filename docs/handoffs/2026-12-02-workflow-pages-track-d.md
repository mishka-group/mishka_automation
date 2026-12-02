# 2026-12-02: workflow pages, Track D (Decisions, #30)

Branch `feat/wf-d-decisions`. ADR 0007: a decision card is its wait. Read `docs/agents/admin-pages.md`
first; this file lists what Track D added and what other tracks plug into.

## Contracts

| Contract | Where | Use |
|---|---|---|
| Card columns | `Resources.Fragments.WaitCard` on `MishkaAutomation.Wait` | `card_class`, `title`, `asked`, `answer_kind`, `reason_kind`, `answered_where`, `waited_seconds`, `then_text`, `given_to`/`given_by`/`given_at`/`given_note`, `remind_at`, `reminders_sent` |
| Card map | `MishkaAutomation.Decisions.Card` (guarded_struct) | the `decision` map: `subject`, `body`, `chips`, `look`, `next`, `back_to`, `why`, `step_name`, `step_number`, `steps_total`, `workflow_id`, `workflow_name`, `project_name`, `run_number` |
| Made when the wait opens | `Changes.PutCard` (global `create` change) | class, title, `asked`, end time, first reminder; never fails a wait |
| Card classes (plugins) | `MishkaAutomation.CardClass`, `CardClasses` (`ask risk out pub`), `Plugins` kind `:card_classes`, event `automation:card_classes` | an extension's classes are asked first; a step type may name `"card_class"` in its decision; `PluginCase` checks `:card_classes` |
| A step that publishes | `use MishkaAutomation.StepType, publishes: true` | a card before it is a Public change |
| Card end time | step `timeout_hours` (now optional) > workflow `limits.card_hours` > site `automation.cards.ends_after` (24 h) | `Decisions.Settings.card_hours/3` |
| Site card defaults | `MishkaAutomation.Decisions.Settings` (keys `automation.cards.*`), registered by `Plugins.CardSettings` on `settings:register` (Automation tab, group Decisions) | Track H's Settings shell shows them; the Decisions page edits them too |
| Deck reads | `:deck_waiting`, `:deck_answered`, `:deck_expired` (`MishkaAutomation.deck_*`) | only cards the actor may answer (`Preparations.MayAnswer`, in SQL); `allow_global` for a master on All sites |
| Answers | `:answer` keeps how (`Changes.KeepAnswer`) and is checked (`Validations.AnswerShape`); `:give`/`:take_back` (`give_card/4`, `take_back_card/2`) | a refusal needs words; a card goes only to someone who may answer (`Validations.GivenMayAnswer`, `MayAnswer.may?/2`) |
| Reminders | AshOban trigger `:remind` (`Changes.Remind`), every minute | quiet hours move a reminder, never the end |
| Notifications | `Decisions.Notices`: `automation:card:new`, `:given`, `:reminder` through core `Notify` | link `/admin/dashboard/automation/decisions?card=<id>` |
| Menu count | `Changes.CountCards` → `Sidebar.Counts.put("automation.decisions", n, tone, site_id)` | after every card change |
| Page slots | `automation.decisions` `:tab` (own: `Decisions.Parts`), `:panel`, `:card_action` | `PagePartsCase` covers the own tabs |
| People | `Decisions.People.may_answer/2`, `who/1` | who a card may be given to; the "Who may answer" sentence |
| Telemetry | `[:mishka_cms, :automation_card, :given | :reminded | :held | :counted | :answered]` | |

Policy changes in `wait.ex` (body edits, said in the commits): a bypass lets the decision or the
workflow area read the deck and answer; `:remind` joins the engine's AshOban bypass.

## Checks

- `MIX_TEST_PARTITION=_wfd mix ci`; the decisions tests: `test/mishka_automation/decisions/`
  (card, deck, answer, remind), `test/mishka_automation_web/decisions_page_test.exs`,
  `decisions_parts_test.exs`, the `:card_classes` contract in `plugin_contracts_test.exs`.
- Chrome on port 4020 (`mishka_cms_automation_wfd`, host worktree `mishka_cms_wfd`), as the dev
  master on `wfd.localhost` (the local DB's master site host was renamed so its cookie does not
  clash with other hosts on `localhost`) and as `admin@site-a.test`: skeletons, the deck with its
  counts and the menu count, a question refused without an option then answered, Reject refused
  without words then kept with its reason, Give and Take it back, Approve with "Follow the run"
  and the next card chosen, Answered lately and its drawer, the Answered tab's summary, Reminders
  and end times refused with no channel then saved, a card ending live into Expired with its
  drawer, 390 px, and an empty deck for another site's admin. Screenshots
  `scratchpad/screens/wfd-*.jpg`. Bugs found there are fixed in `def6274` and `5d8bb2f`.

## Not done, or open

- [ ] **Ask for changes is proven end to end only after Track X merges.** D answers the card
      `%{"answer" => "changes", "back_to" => step, "note" => …}`; the approval follows `changes`
      with `back_to` in its output, and X's walk (`0815068`, `Walk.send_back/2`, counted against
      `loops.default`) sends the run back. Until X is on the shared branch the run only ends on
      the `changes` outcome. At the merge, add the engine test: a card sent back twice, then only
      Approve and Reject (the card's `round`/`rounds_cap` hide the button; `AnswerShape` refuses a
      third round with "Decide now").
- [ ] "When it ends: ask the next person / the owner" is saved but the `:expire` trigger still
      stops the run (default "stop the run"); the expire path is engine-adjacent and was left.
- [ ] Email for cards: the channel is saved; delivery is the core `Notify`'s per-type channels.
- [ ] Countdown turns amber under an hour only when the card is drawn (`# core:` the `Countdown`
      hook could take a `data-warn` threshold).
- [ ] Forms are page forms on the wait's actions, not gervaz forms: gervaz has one form per
      resource, and the card has three update forms (`FRICTION.md` row).
- [ ] A question whose form is not one choice field draws plain text inputs, not the gervaz form
      the plan names.
- [ ] No core step type publishes or is `:permanent`, so on a plain install every approval is an
      Outside action; Public change and Risky action come with an extension's step (tested with a
      plugin class).
- [ ] A rejected approval or question follows its `rejected` outcome; with no pipe on it the run
      ends as succeeded, not "stopped" as #30 words it. The same for an ended card (an approval
      times out as `on_timeout`, `reject` by default). Saying "stopped" is the engine's (Track X).
- [ ] The menu count is put by the process that changed a card: cards made by another node or a
      `mix run` reach the menu at the next change on the server.
- [ ] The live arrival of a card was proved by the LiveView test, not in Chrome (the host was too
      slow under the shared load to start a second run during the walk).
- [ ] Hidden as AI or later stages: lessons, Evidence, the level tip, coding job, People's "Who
      answers what", Chat.
