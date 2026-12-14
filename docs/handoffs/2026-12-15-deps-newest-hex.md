# Handoff: every dependency at its newest Hex release (2026-12-15)

Branch `deps/newest-hex` on master `77799cd4`. PR open, not merged: the full suite has 10 red
tests that master carries on its own (below), and Credence and ex_dna are red with it, so the merge waits on the owner.

## Done

- **`mix.exs`**: every requirement names the newest stable Hex release (checked on hex.pm):
  `mishka_cms_core` 0.0.9, `mishka_gervaz` 0.0.15, `mishka_installer` 0.1.19, `guarded_struct`
  0.1.12, `mishka_slug` 0.0.5, `mishka_cms_builder` 0.0.4, `ash` 3.42, `ash_postgres` 2.16,
  `ash_oban` 0.10.3, `oban` 2.24.3, `req` 0.7.5, `lazy_html` 0.1.16, and the dev tools.
- **`mix.lock`**: refreshed in a copy with no sibling repos next to it (`mishka_dep` takes
  `../<name>` otherwise), `mix deps.update --all`, `mix deps.unlock --unused`. `mix hex.audit` and
  `mix deps.audit` are clean.
- **Held back** (`mix hex.outdated --all`):
  - `phoenix_live_view` stays 1.2.16 (owner): 1.2.17 breaks the core's authoring tokenizer,
    mishka-group/mishka_cms_core#223. It is not in `mix.exs`; only the lock holds it, so any
    `mix deps.update --all` moves it, and `mix deps.update --dry-run` is not a dry run.
  - `igniter` 0.9.0: held by `igniter_css` (through `mishka_cms_core` 0.0.9), which asks
    `igniter ~> 0.8.3`. The requirement is `~> 0.8.6`.
  - `bcrypt_elixir` 4.0.0: held by `mishka_cms_core` (`< 4.0.0`) and `ash_authentication`.
  - `zoi` 0.20.0 and `llm_db` 2026.12.1: held by `req_llm`.
  - `jido` and `ash_jido` are git dependencies on purpose (Jido 3, ADR 0002); their pin does not move.
- **Ash 3.42**: no keyset is built on a non-keyset read now. Automation's two keyset readers
  (`Control.Page.log/5`, `Control.Receipts.page/4`) read keyset-only actions, so nothing changed;
  `docs/agents/ash.md` says so (hard rule 24). Nothing here used the core 0.0.9 changes
  (`LanguagePlug`, `LocaleRouting.target/3`, the rewrite marker, `localize_translate`).
- **Two `mix sobelow --config` findings that master already had** (`DOS.BinToAtom` in
  `Hub.Tool.read_action/1`, `DOS.Regex` in `Test.Case.words/1`) carry a `# sobelow_skip`, as
  `Helpers.Reads.key/2` does.

## Checks

Run in the Hex-only copy. Clean: format, `compile --warnings-as-errors` (dev and test), the
spark checks, credo `--strict`, sobelow, `deps.audit`, `hex.audit`, unused deps. Red, and red on
master's code too: `mix mishka_automation.credence` (39 findings in `test/`, Credence 0.8.1 is
the version master had) and `mix ex_dna --max-clones 0` (14 clones in `lib/`; ex_dna 1.5.4, the
version master had, finds the same 14). Dialyzer was not run: the disk had under 2 GB free, and
its PLT needs more than that to stay above the 1 GB line.

The full suite, `--max-cases 2`: 3829 of 3839 tests, 49 doctests, 4 properties pass, in 386 s.
Ten tests fail, none because of a dependency; each fails the same on the code of master:

| Test | Why |
|---|---|
| `PermissionNamesTest` "follows the grammar" | `hooks/hub_default_rules.ex` writes `"automation:tool_change:*"` and six `accounts:...:*` names that the grammar refuses |
| `Workflow.FormLayoutTest` "no field spans more columns" | `Hub.RuleForm` spans 2 fields in a one-column grid (gervaz 0.0.14 and 0.0.15 both default to 1) |
| `Dev.GeneratorNamesEveryInputTest` | `Dev.Generator.hub_mcp/1` does not name `people` and `why` of `HubMcp :add` and `:master_add` |
| `ForeignKeyIndexesTest` | `mishka_automation_hub_rules` has no index on `made_by_id` and `site_id` |
| `CrossSiteTest` (3) | `Wait :document_cards` and `HubRule :keep` are not listed in the test; its master get calls `HubMcp :master_get_archived`, which finds archived rows only |
| `AdminHomeTest` "the entry is a link under Plugins" | the test's sidebar list lacks `automation.hub.clients` and `automation.hub.mcp` |
| `Builder.AssistantConnectTest` (2) | the test reads `#pb-agents-details[hidden]`; the released builder 0.0.4 closes it with `inert` (the unmerged builder branch `feat/editor-agents` is what the test followed) |

## Next

- The owner decides the ten: seven are test or resource fixes in this repo, two wait for the
  builder to release what `feat/editor-agents` holds, and one (`FormLayoutTest`) is a layout choice.
- When `igniter_css` allows `igniter` 0.9, raise it. When the core fixes #223, drop the lock hold on
  `phoenix_live_view`.
- A fresh copy needs `MIX_ENV=test mix ash.codegen setup` before `mix test` (gitignored migrations).
