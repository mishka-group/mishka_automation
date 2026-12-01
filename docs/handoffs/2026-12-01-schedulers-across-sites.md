# 2026-12-01: the engine's schedulers run across sites

## Done (branch `feat/stage-0-ground-work`)

- In the host, `Wait :expire` (every minute) and `Run :advance` (every five) failed with "require
  a tenant": AshOban's scheduler reads with no tenant and both resources are `global? false`.
- Both triggers now read through `:engine_read` (`multitenancy :allow_global`, keyset) with
  `use_tenant_from_record? true`: one query over every site per tick; each job runs in its row's
  site. Only AshOban's private context passes `:engine_read` (`docs/agents/ash.md`).
- Checked: `deps/ash_oban` (`list_tenants`, the scheduler, `build_trigger/3`); no site-tenant
  trigger or site-listing helper in mishka_cms_core, mishka_blog or mishka_document, so none
  added to core.

## Checks

- `test/mishka_automation/engine/schedulers_test.exs`: two sites; the `:expire` scheduler ends the
  due wait in each and leaves the later one open; the `:advance` scheduler runs each site's
  orphaned run and leaves a cancelled one; a person reads nothing through `:engine_read`.
- `mix ci` green.

## Guessed

- No index for the cross-site query (`state`, `until`): tables are small for now.

## Next

- [ ] An index on open waits' `until` when waits grow: done when `mix ash.codegen` adds it.

## Questions for the owner

- None.
