# One model provider page, real (1): #264

Stage 2 of the AI plan (#256 to #268). The Provider page (`/automation/settings/providers/<slug>`,
board "Opens from Settings: one model provider", issue #73) now draws its states, numbers,
Overview, Keys tab, key window and "Test it" from real rows. The Models tab, Add a model, the
Limits tab and Settings' Models part are #265.

## Where

- Page: `lib/mishka_automation_web/live/admin/dashboard/settings/provider.ex`.
- Numbers: `MishkaAutomation.Spend.Page.provider/5` (2 queries: the month's day lines, and the last
  7 days' usage rows for the refusals) and `job_calls/6` (1 query, today's usage rows, one count
  per job).
- Key window: `MishkaAutomation.Settings.ProviderKeyForm` (gervaz form, no table, four faces:
  `key`, `address`, `replace`, `second`), saved by `MishkaAutomation.Settings.ProviderKeys.save/3`.
- "Comes from the plugin": `Settings.Providers.plugin_name/1`.
- A refusal of a length reads "Good at: at most 120 characters." (`Providers.said/1`).
- The key noun: `ConnectionSetup` reads `context: %{secret_noun: :key}`.

## What it does

- States: Connected (green, pulse), Testing… (indigo, pulse), Turned off (grey), Not connected
  (indigo, no pulse). Bands: turned off; no key yet or no address yet (dashed); testing and its
  end (#263); "Connected just now" (connected, never tested, its last key sealed in the hour).
- Tiles: spend this month (of all models), calls today, refused this week, prompt cache hits
  (cache reads over the input tokens). They are read once the page is connected (skeletons
  first) and again in place on each new usage row (`Topics.spend/1`). A person who may not read
  usage sees a dash.
- Overview: facts (address, its key, runs that start by themselves, conformance test, the plugin),
  "Open its connection", each job's calls today (skeleton lines until read).
- Keys tab: a stream of its keys (used for, sealed, last used, health), cards on a phone.
- Key window: "Seal it and test" seals the key, makes the row and its models (every model the
  plugin lists, on the first key) and starts the test; the window says "Testing…" until the test's
  first call answers. A key the provider refuses keeps the window open with that sentence. The
  second key is "Seal the key" and is not tested.
- Turn it off asks why (needed) and has Undo.
- "Test it": a refused key (401, 403) stops the run at its first call; a failed line shows
  "<Check>: <sentence>"; the outcome names the check that failed.

## Open

- The first key lists 13 (Anthropic) to 24 (OpenAI) catalog models, and the test then runs every
  check on each. Which to test first is #265 (FRICTION).
- A model's calls on the Models tab and Settings' facts are still samples (#265).

## Gotchas

- `Usage.provider` holds the kind, so a provider's numbers filter by kind and its model ids
  (FRICTION).
- The page's code stays in core modules: the boundary test refuses an AI module named outside
  `MishkaAutomation.AI` (FRICTION).

## Tests

`provider_page_test.exs` (18), `settings_record_pages_test.exs` "one provider" (11),
`provider_test_it_test.exs` (7), `ai/conformance_test.exs` (15), `settings_providers_test.exs`,
`connection_test.exs`.

## Host

No new columns. `ProviderKeyForm` has no table. The host does not need `ash.codegen` or
`migrate` for this change.
