# Handoff: more than one server of a site's own, and removing one

2026-12-27. `docs/ai.md` ("A kind at an address may be added again and again") says what it does.

- **Never look a provider up by its kind.** A step and a job name the model's row, Knowledge's settings the provider's
  slug, a usage row its `provider_id`. `Spend.Page.own/3` says which calls are a provider's: by its row, and for a row
  that names only the kind (samples, older ones) by the kind.
- **The page under a kind's key** (`…/provider/local`) adds the next server of that kind. A provider's slug is never the
  key of a kind that needs that page (`Changes.ModelProviderSlug`), so a server named "Local" gets `local-2`.
- **What may be removed:** `Settings.Providers.removable?/1`, a provider whose kind `needs` an address. A hosted one is
  turned off.
- **What keeps it:** `Validations.ModelUnused` (jobs, second models, the steps of workflows that are not archived, in the
  draft and in the live version, by `Workflow :holding_model`) and `Validations.KnowledgeUnused`. They stand on the
  actions, so whoever calls those is held, and removing one model asks the same.
- **What stays after it:** the usage rows and days with its `provider_id`, and the connection of its key. An open card
  about its cap is closed, and runs its cap held go on.
- **Left as it is:** "By model" in Budgets adds up the models of one name and kind, so two servers that serve the same
  model are one line there. Each server's own page tells them apart.
- **A host** needs no `mix ash.codegen` and no `mix ash.migrate`.
- Tests: `test/mishka_automation/settings/own_servers_test.exs`, "a second server is added beside the first…" and "a server
  a job uses is not removed…" in `test/mishka_automation_web/provider_page_test.exs`.
