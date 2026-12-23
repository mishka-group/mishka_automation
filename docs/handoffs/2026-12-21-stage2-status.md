# Stage 2 (AI) status, end of 2026-12-21

Start here when you continue Stage 2 (#18, milestone 0.0.3) in a fresh session. Each stage has its own handoff in this folder. This page says what is done, what is next and what to watch.

## Closed on 2026-12-23 (read this first)

Stage 2 is done: #266, #269, #73 and #18 are closed. Every look in Chrome that the lists below name was taken, as a master and a site admin, with real models; the full suite was green on `2ddf001d`. What goes on from here:

- Small display points: #306. Counting a call that a person stopped: #320.
- Knowledge with AI: #247, its last parts #316 and #317. The assistant: the plan on #195, #322 to #327.
- Waiting for other libraries: #270, #280.

The rest of this page is the history of the stage.

## Where it stopped on 2026-12-22

Everything planned is built and on master. These things are left before #266, #269 and #18 can close:

1. **The two red checks are fixed** (2026-12-22): a site may have a read ask first, so the Daily digest has the path for a refused read; the steps after a run's end are a list, which Dialyzer reads whole (`run/page.ex` `after_step/2`).
2. **The six small display faults are fixed** (2026-12-22, #266). Left: one look at them in Chrome, By model at 375 px first, since no test sees its layout.
3. **The nine small faults** seen while writing the guide are fixed (2026-12-22, #295): eight here, the second line from one dot in mishka_cms_builder (PR 90), which the host has once that PR's branch is checked out and its JavaScript bundled. Left: one look at each in Chrome, by the list on the issue.
4. **The owner's guide:** done, with its pictures (`2026-12-22-ai-guide.md`), and so are the developer docs. Its Agent example, run for real, found [#304](https://github.com/mishka-group/mishka_automation/issues/304) (fixed: the step says which tools it was not given, and ends before the first call when none is left) and [#305](https://github.com/mishka-group/mishka_automation/issues/305) (fixed: a note an agent kept in a run names its workflow, and a turn's text starts at its left edge). Checking them against the code found three gaps of the agent step. A "Never allowed" rule now stops its tools ([#300](https://github.com/mishka-group/mishka_automation/issues/300), fixed), by every name of the act it names ([#302](https://github.com/mishka-group/mishka_automation/issues/302), fixed: `Hub.Rules.Names`). The site's limit on rounds now stops the step ([#297](https://github.com/mishka-group/mishka_automation/issues/297), fixed), and the Library counts its calls ([#296](https://github.com/mishka-group/mishka_automation/issues/296), fixed).
   Four small gaps of tools beside them are fixed too (2026-12-22): "Use a CMS tool" takes every tool the Library offers (`knowledge.save`), a tool's Calls name a master, the Audit warns of a step the site never allows, and a run's summary says when a call a person allowed was then refused. Left: one look at each in Chrome.
   The card of a "Use a CMS tool" step says what the tool gets, in words and whole behind "What it hands the tool", with secrets hidden, and what runs after the yes is what it showed ([#308](https://github.com/mishka-group/mishka_automation/issues/308), 2026-12-22, `Tools.Handed`). When the workflow's level asks before such a step, a message or a web request, that card is the same one, with one yes ([#310](https://github.com/mishka-group/mishka_automation/issues/310), `StepType` `card/2`, `Engine.Step`), and a run counts the steps a person made (`Draft.own_steps/2`). Left: one look at each in Chrome.
5. **The faults of the walk through the pages** are fixed (2026-12-22, #266, #269): a workflow's state, banner and counts read its runs outside the sandbox (`Workflow.live_runs`); a run a person stopped by a refusal reads as stopped; the web address step saves the sandbox outcome it shows; "If you approve" lists only what an approval leads to, and a CMS tool step says what its own tool does (`StepType.effect_of/2`); a workflow brought back names who did it; the note on the conformance test judges every provider that is on; no chip says 0 before its count is read (`Components.count_loading/1`). Left: one look at each in Chrome.
   The last display faults of its check in Chrome are fixed too (2026-12-22): a row of Workflows says "Stopped" also after more runs of the day, no page draws a 0 for a count not read yet (`unread_counts_test.exs` opens every admin page before its reads arrive, so a new page is in it by its route), and workflows archived together leave the list. Two parts are in other repos: the open list of a picker keeps its order with mishka_gervaz PR 82 (a pick taken off keeps its place without it), and "Back to editing" stays in its bar with mishka_cms_builder PR 90. Left: one look at each in Chrome, after the host has both branches.
   The five faults that check found are fixed (2026-12-22, #269): a step that ended without its work says so in the run's Log and Journal and on the workflow's page, as the run's page does (`StepType.fell_short?/2`); a bulk action whose workflows all left the list says so; a refused publish brings its reason into view and focus. The rest is in the same two branches: mishka_gervaz PR 82 (from `7ba5863`: an archived row leaves the picks, an open picker stays in place) and mishka_cms_builder PR 90 (from `1339d92`: the preview's bar at 1000px). Left: one look at each in Chrome.
   The acceptance test of the template (2026-12-22, #269) found five faults, fixed: a call a budget stopped is not tried again, says what to raise and links the budget (`Spend.Gate.refusal?/1`); "Ask for changes" can change the title; a budget with calls of no known price says so in sentences (`Spend.Words.of/3`); a workflow with only a day budget shows it; a refused answer of a template is a plain sentence under its question. The Control room's trace shows a step that ended without its work as a warning. Its second run found three more, fixed: a change of one setting of a step changed others (`settings_kept_test.exs` holds the whole class), a refused tool showed Ash's own text (`Hub.Error.Raised`), and a note about the title alone lost the draft (a needed text that holds only the title is asked again; recorded on `deepseek-v4.1-flash`). Left: one look at each in Chrome. A note that goes past the facts is obeyed, and a round that changed nothing says so on the card (2026-12-22, #269, `Extract`).
   Two tabs no longer overwrite each other (2026-12-22, #269): archiving, pausing, resuming and bringing back a workflow, and every move of a note, hold the state they start from in their own `UPDATE` (`Changes.StillThere`), and so do cancelling a run, revoking a key and removing an MCP or a server; a bulk action names what was moved before it, and its Undo holds only its own. A step's drawer counts "Finished well" as the workflow's page does. The amber stop of such a step on the run's page is the core's (`Stepper`, mishka_cms_core PR 234). Left: one look at each in Chrome.
   One run's page crashed when a run ended between its two reads of it (2026-12-22, #269): its row and what is worked out from it are one query now (`Run.Page.read/2`), and the panel is tested for every state with and without an `ended_on` (`run_page_test.exs`).
6. **Then:** the full suite and all linters once more, one look in the browser, and close the issues.

**Answer from notes (#313, stage D of #247) is built** (2026-12-22): `ai.answer` writes an answer from the hits of a Search Knowledge step, each sentence naming its notes, or takes `no_answer` (`docs/ai.md`, "Answer from notes"). For who builds #314 next: the `prompt` of an AI step is a fragment of its own now (`AI.StepType.PromptFields`), so `notes` and `keep` go beside it and not in `CallFields`, which `ai.answer` takes and which must stay reading nothing; `AI.Fence.blocks/1` puts found notes in a message as data, and `Knowledge.Answer.sources/1` numbers hits. `AI.Step.request/5` takes a step's own `messages:`.

**An AI step reads notes and lessons before it asks and keeps its answer after (#314, stage C of #247) is built** (2026-12-23): two hooks of the step pipeline, "Add notes and lessons" and "Write memory", over `Knowledge.StepNotes`, with a switch each on the step (`docs/ai.md`, "Notes and lessons before, a note after"). A lesson is read when it is a note of the kind `lesson` that is `fresh`, of the workflow, its project or the site; "Keep this as a lesson" makes them (#315). A `before_run` plugin may hand a step data in its settings for one call, and both events carry the run's data, the step's context, `log` and (after) `effects`. Left: one look in Chrome at the two switches and at a run's "What it read", as master and site admin (#317).

**The small gaps of the first stage** (2026-12-23), one commit each: Escape asks before a typed form is lost with other windows on the page (#77; the press is sent whole in tests by `ConnCase.press_escape/1`), a skipped step says why (#57), "Saved just now" and "It ends" (#72), a publish refuses a connection the site does not have (#10, `Connection.Missing`), the Cost group of the export (#29), three tabs on a phone (#152), a card's evidence and risk sentence from its step (#148, #30), and why a step is asked again (#12, `Engine.Step.sent_back/2`). Then the three that were left: a workflow asks one more CMS permission of whoever starts it (#10, `Workflow.StarterPermission`, one function for every door, asked in `Engine.BeforeStart.rights/3` and in `Memory.Fire`), an agent adds a line to its waiting question or takes it back (#13, `Hub.AskedCard`, two fixed tools of the hub; both live in the card's `decision`, so no new column), and what a plugin sets a step to holds for every part of it (#311, `Engine.PluginSettings`). New columns for a host: `starter_permission` on the workflows and `plugin_settings` on the step runs. From the look in Chrome: a card says what a yes leads to in its step's own words (#30), the export opens with Cost on (#29), and Test it counts as a use, so "Saved just now" goes (#72).

**After the second look in Chrome** (2026-12-23): the lane of a workflow takes where a step stands from `Run.Page.at/3`, as the run does, so a waiting retry is not "Failed here"; an outside tool's Overview names what it takes from `Hub.Page.ToolInputs`; the Code view says each key it does not take over (`Builder.Code.left_out/2`; the level stays); Try it shows the answer once its card is approved, and the card links to it (`Hub.Tried`, `tried_on` of `Hub.Call.run/4`); removing an outside server ends the cards of its tools (`Hub.AskedCard.server_removed/1`, state `cancelled`). A card of a run's own step that asks about that server's tools only (`outside` of the card) ends too and wakes its run (`%{"gone" => server}`): the agent is told, a "Use a CMS tool" step fails with why; one that asks about another tool too stays. A failed capture has Remove.

The suite's media files go to a folder under the system's temporary one (`config/test.exs`, `media_static_dir`), removed when the suite ends.

## Done (on master, issues closed)

| Issue | What works now | Handoff |
|---|---|---|
| #255 | Model providers, their keys, models and jobs; a model takes a job only after it passes the conformance test | `2026-12-21-ai-ground-providers.md` |
| #256 | The model call (`AI.Call.text/object/stream`) on both wires, key-safe log filter with its own heir | `2026-12-21-ai-call.md`, `2026-12-21-key-log-filter.md` |
| #257 | Usage rows, day rollups, budgets (`MishkaAutomation.Spend`) | `2026-12-21-usage-budget-rows.md` |
| #258 | The budget gate: worst-case hold before each call, cheaper model at 80%, held calls | `2026-12-21-budget-gate.md` |
| #259 | AI steps `ai.generate`, `ai.extract`, `ai.classify`; a slow-down keeps billed answers | `2026-12-21-ai-steps.md` |
| #260 | `ai.agent`: hub tools as the run's person, Tool review card, caps (ADR 0043) | `2026-12-21-ai-agent.md` |
| #261 | `ai.compare`: 2–3 candidates and a judge on another model, fenced answers | `2026-12-21-ai-compare.md` |
| #262 | Skills: rows, import task, SKILL.md in the stable prefix, `read_skill_file` (3 a call) | `2026-12-21-skills.md` |
| #263 | Conformance test and "Test it", recorded on Claude Haiku 5.5 and OpenCode Go | `2026-12-21-ai-conformance.md` |
| #264 | The Provider page: states, tiles, Overview, Keys, key window; a refused key saves nothing; key pages log no events | `2026-12-21-provider-page.md`, `2026-12-21-provider-page-check.md` |
| #265 | Models tab, Add a model, Limits, Settings' model numbers | `2026-12-21-provider-models.md` |
| #267 | Trust and budgets: This month, Today, By model, New budget | `2026-12-21-budgets-page.md` |
| #268 | Spend on People, One person, Overview, Control room | `2026-12-21-spend-pages.md` |
| #274 #275 | `ai.agent`: a fallback on another wire keeps its own message; skill files read in the loop, one use a step | `2026-12-21-ai-agent.md` |
| #282 | `ai.agent`: a turn keeps why its fallback model answered, said on One run | `2026-12-21-ai-agent.md` |
| #283 | The one-call AI steps go on from their finished skill reads after a slow-down | `2026-12-21-ai-steps.md` |
| #273 | `ai.agent`: a tool never runs twice after a node stop (ADR 0044, `HubClaim`) | `2026-12-21-ai-agent.md` |
| #277 | `ai.compare`: a slow-down keeps a candidate's skill reads and a judge's first verdict | `2026-12-21-ai-compare.md` |
| #276 | Usage key `run:step:visit:attempt:turn:call`; retries and crash replays bill and count right | `2026-12-21-ai-steps.md` |

## Next, in this order

1. **#281 is fixed** (found in the real Test it run, where Claude Haiku 5.5 and OpenCode Go `deepseek-v4.1-flash` both passed on local-store): a master replaces a key, an address's model is named by its id, and a refused jobs save says the job and the model in a toast and moves to its row.
2. **#265 is checked in Chrome** (2026-12-22): its fixes pass, and the four things left are fixed (`2026-12-21-provider-models.md`, "After the second browser check"). Left to look at once in Chrome: the first open of Add a model and of a model's drawer stays at its top, and Remove.
3. **#266:** built: the AI steps in the Builder, "Run it for real", the Audit's lines and the Library's step (`2026-12-21-ai-builder-inspector.md`), the costs on One run, Runs and Workflows (`2026-12-21-run-costs.md`), and one workflow open in two pages (`2026-12-22-builder-two-pages.md`). Left: the checks in the browser.
4. **#269, first part done** ([handoff](2026-12-22-ai-template-and-ask.md)): the template "A URL to a draft blog post, with approval", `MishkaAutomation.ask/1`, the tests of a hostile page and one real recorded run. The security review is done (`docs/ai-security-review.md`, 2026-12-22): every gap it found is fixed, the four it filed too (#290, #291, #292, #293). Left: the owner's guide, the check in Chrome and the stage's close.
5. **Follow-ups:**
   - #270: Anthropic server-side fallback on a stream (text and typed output send it).
   - #271 is built: a Knowledge space names a provider ([handoff](2026-12-22-knowledge-on-providers.md)). #294 is built: its embeds and reranks keep usage rows and pass the budget gate. Left: a look in Chrome.
   - #287 is built: a run held midway by a budget waits and keeps its place (ADR 0045, `docs/ai.md` "A run held midway"). Left: a look in Chrome.
   - #309 and #298 are built (2026-12-22): a model keeps a price for cached tokens read and one for tokens written to the cache (`docs/ai.md`, "Usage"), and a provider has no mark "the default". A host needs one codegen and migrate. Left: a look in Chrome.
   - #312 is done (2026-12-23), the first part of Knowledge with the AI step (plan on #247): a captured note gets its summary and tags from the site's model, in one private question that leaves no run (`docs/knowledge.md` "Enriching", `docs/ai.md` "A private question"). The note's page says which model wrote them and the cost.
   - #315 is built (2026-12-23): a rejection kept as a lesson is a note that waits for a person (`docs/knowledge.md` "A lesson from a rejection"), told by the new event `"automation:decision:answered"`. A host needs one codegen and migrate.
   - #45 and #9, first part built (2026-12-23): `MishkaAutomation.API` is what another extension calls, and `usage-rules.md` shows it with code `api_test.exs` compiles. An extension's question to a person is a card with no run (`MishkaAutomation.API.Card`, purpose `:extension`). Who it asks needs the Decisions permission too. Left: a look in Chrome, checks, evals, channels and overview blocks as plugin kinds.
   - #221 is built (2026-12-23): the People table is a gervaz table on streams, and a change reads and draws only the rows it moves (4 queries for a run started, however many rows are shown; it was 11 with 30 rows). No migration. Left: a look in Chrome.
   - #166 is closed without a state machine for `Run` and `Wait` (2026-12-23): it checks the record as it was read, their `filter` checks the row. The moves that had no such filter have one now: a card's time that comes as it is answered, a request closed by its workflow, and an Undo pressed in two pages.
   - #82 (a receipt of a run's tool step), #37 (a price list that cannot be read) and #33 (Alt with the arrows) are not built: what is missing and a proposal are on each issue.
   - #316 is built (2026-12-23): a recording is written out by the site's model for voice notes before it is kept (`docs/knowledge.md` "A recording"). A host needs one codegen and migrate (`usages.seconds`). Proven with the stand-in provider and answers in the shapes OpenAI documents. **Open: the hand check with a real provider.** Neither provider we test with (Anthropic, OpenCode Go) writes out speech. It needs one of: an OpenAI key, a Groq key (as another provider at `https://api.groq.com/openai/v1`), or an own Whisper server that answers `POST /audio/transcriptions`; then a short mp4 or webm recording in Capture, and its minutes and cost noted here. Capture takes an mp3, m4a, wav or ogg where the running core does (mishka_cms_core#237).
   - #280: a crash of a key page logs no typed key now. Left: use `log: false` on the core's `use` once mishka_cms_core#234 is merged and released.
6. **Open owner questions:**
   - Budgets beside the ledger as on the board, or the #168 tabs (asked on #267).
   - `knowledge:search:before` and `:after` fail closed, as every gate (#299): a failing plugin refuses the search and is named, one that exports `optional?/0` is left out and said.

## How the work ran

- **Roles:** Fable plans; Opus builds and fixes in a detached worktree under `../_lanes/<name>`; Sonnet verifies the code and checks the page in Chrome; Haiku runs the e2e.
- **Commits:** each one goes on master and is pushed. The pre-commit hook always runs.
- **The host:** after a resource change, run `mix ash.codegen <name>` and `mix ash.migrate` in the host, then restart the host's server. The automation path dependency is not reloaded on its own.
- **Real AI calls:** keys live in an env file outside every repository, read through `MISHKA_AI_TEST_ENV`. Use Claude Haiku 5.5 first, and always test OpenCode Go `deepseek-v4.1-flash` on both wires. Keep `max_tokens` small, record once, scrub the keys, and never retry after a 429.
- **Test fixtures:** recorded answers are under `test/fixtures/ai/`. The recorded tests replay them with no key and no network.
- **CI:** the repository is public since 2026-12-22, so GitHub Actions runs the linters and the full suite (four machines) on every push to master.

## Gotchas

- `deepseek-v4.1-flash` is a reasoning model. Both wires need room to think on top of `max_tokens` (`Provider.most_tokens/4`). An answer its thinking cut empty is the sentence "The model used all its tokens thinking and gave no answer…".
- Plugin gate events fail closed (`MishkaAutomation.Helpers.Chain`, f563b5d9). A plugin that raises on `ai:before_call`, `ai:tool:before_call`, `hub:checks`, `hub:rules` or `hub:open_gate` refuses or holds the call, naming the plugin. The full table is in `docs/hub-security-review.md`, under "Plugin gates fail closed".
- A key typed in a LiveView form must never reach the event log, whatever the host's `filter_parameters` is.
- Postgres reaches its connection limit when many lanes run at once. Run tests with `--max-cases 2–4`.

- Real keys are never typed into a page. To use them on the local CMS, a throwaway `mix run` script reads `_local/ai-test.env` and calls `Settings.ProviderKeys.save/3` as the master. local-store now has its real Anthropic key with only Claude Haiku 5.5 on, plus an OpenCode Go provider with `deepseek-v4.1-flash`. The jobs are Default Haiku (fallback deepseek), Writing deepseek and Judge Haiku.
