# One model provider page, real (2): #265

Stage 2 of the AI plan (#256 to #268). After #264, the Provider page's Models tab, "Add a model",
"Use it for a job", a model's drawer, the Limits tab and Settings' Models and providers part read
and write real rows. No Sample chip is left on these parts.

## Where

- Page: `lib/mishka_automation_web/live/admin/dashboard/settings/provider.ex`.
- Models tab calls: `MishkaAutomation.Spend.Page.model_calls/5` (1 query on today's day lines, one
  filtered sum a model), read once the tab opens (skeleton) and again in place on each usage row.
- Settings' numbers: `MishkaAutomation.Spend.Page.models/4` (1 query on the last 7 days' usage
  rows: the jobs' calls today, the cache, the refusals and fallbacks), built into the six notes by
  `Settings.Providers.facts/3`. Settings now follows `Topics.spend/1` too.
- Forms (gervaz, no table): `Settings.ProviderModelForm` (faces `add` and `price`),
  `Settings.UseForJobForm` (job cards, effort, the judge notice), `Settings.ProviderLimitsForm`.
- The plugin's list: `MishkaAutomation.ProviderCatalogModel` (Simple data layer,
  `read_in_process`, search, 20 a page), its cells `MishkaAutomationWeb.Settings.CatalogCells`.
- The current models: `AI.Provider.catalog/1` marks `current?` (newest by release date of each
  family; `family/1` drops the version tokens of the id). `Settings.ProviderKeys` adds only those
  on a first key.
- Testing one model: `ModelProvider :test` takes `models`; `testing_models` keeps them until the
  test ends, and `AI.Conformance` tests only them. **New column: the host needs `mix ash.codegen`
  and `mix ecto.migrate`.**
- Limit defaults: `ModelProvider.defaults/1` (Automation's, overridden by the plugin's `limits:`).

## What it does

- Models tab: a stream, 20 a page with "Show more models", and with more than 20 a search by name or
  id (`Settings.Providers.found/3`) in all of them, no query; the calls column is the usage rows; the
  empty states and the line under the table are the board's.
- Add a model: the plugin's models not added yet (current first, a "current" chip, a search), and
  a model by its id with its name and prices. "Add and test it" adds it, tests that model alone,
  says "Running the test…", then closes with `"<name>" passed the conformance test. A job can use
  it now.` or keeps the window open with why it did not pass.
- Use it for a job: job cards and the effort; the judge and the writer never share a model (the
  board's sentences); the fallback stays, or becomes "stop" if it was this model. A model that is
  off says "Turn the model on first."
- Drawer: what it can do (llm_db's abilities), its calls today, prices, its last test's checks, and
  its prices corrected in place.
- Limits: six developer options in the board's ranges; "A whole number is needed." and "Between
  5 and 900 seconds." under the field; the plugin's defaults until saved.
- Settings: each job's calls today, and with no model to pick, a hint that links to Test it.

## Open

- "· the default" beside a provider is gone since 2026-12-22 (#298): no form set it and nothing read it.
- Minute limits are per node, each its share (#270); the budget gate reads the monthly cap
  (`Spend.ProviderCap`, #272).

## After the browser check

- The drawer keeps the prices just saved: the price face of `ProviderModelForm` answers its
  `model`, so the page reads the drawer's model again (a second Save wrote the old prices back).
- "Add a model" opens on its list and the drawer on what the model can do: `data-panel-focus` marks
  what a gervaz panel focuses as it opens. After a model that does not pass, what was typed stays
  (`add_kept`), and the reason takes the focus with `MishkaAutomationWeb.Helpers.exec_js/3`.
- Settings' jobs list is one column a job on a phone (`JobRows`, a container query).
- Prices are written by `CatalogCells.prices/2` and `dollars/1` only. "your own hardware" is said of
  a model with no price at a local or by-address provider whose plugin lists nothing for it; OpenCode
  Go is by address too, but `llm_db` lists it, so its unpriced model says "price not known".
- The catalog's provider is a `fixed_filters` value, so an empty list with no search says "Every
  model its plugin lists is added."
- A model's `good_at` is the site's words, else the plugin's (`models/1`'s `good_at`, given by
  Anthropic's plugin for its four families), else "Added by hand".
- The catalog stays though the board draws only the form by id: #265's closing comment decided that
  a first key adds only the current models and the rest wait there.

## After the second browser check

- **Focus:** a gervaz form in a panel focuses its own first field as it is drawn, so the first open
  of "Add a model" scrolled past its list to "Model id", and a model's drawer to its prices. Each
  form that stands below what its panel opens on holds an empty `data-panel-focus`
  (`focus_elsewhere/1`, in the form's `:body` slot): the form then focuses nothing. These two are
  the only ones; every other panel's form stands first, or below a line or two. gervaz after 0.0.16
  leaves the focus to a mark outside the form by itself
  ([mishka_gervaz#82](https://github.com/mishka-group/mishka_gervaz/pull/82)).
- **Remove:** a model added by hand has "Remove" in its drawer, after a confirm. `Model :remove`
  and `:master_remove` refuse a model a job uses or falls back to, naming the job
  (`Validations.ModelUnused`, 1 query): the database would have taken the job's row with it. A
  second tab closes its drawer on a model that is gone (`left_model/1`).
- **Another try:** `Settings.Providers.add_model/4` tests a model again when it is on and has not
  passed, with the name and prices typed now. A test that cannot start (one is running still) says
  so under the model's id; the model stays added, and the next press tests it.
- **#288:** `ModelProvider :test` and `:master_test` refuse a model that is not the provider's
  (1 count, only when `models` is given).

## Gotchas

- Settings code may not name an `MishkaAutomation.AI.*` module (boundary test), so the
  `current?` filter in `ProviderKeys` reads the map key, not `AI.Provider`.
- gervaz forms post `form[field]` straight, not `form[values][field]` as the old stand-in form did.
- A Spark `for` inside `attributes do` is avoided: the limits form's attributes are written out.
