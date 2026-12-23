# A theme copied between two sites, 2026-12-23

## Done (#215, ADR 0054)

- `MishkaAutomation.Theme` is the entry: `export`, `compare`, `bring`, `publish`, `undo`. `Theme.Part` is the
  plugin (`automation:theme_parts`), `Theme.Carry` turns a row into an item and back, `Theme.Bundle` reads what
  comes from outside, `Theme.Compare` plans, `Theme.Write` writes and takes back, `ThemeImport` is the row.
- Hub tools `themes.*` (`Theme.Agent`, `Hooks.HubTools`), always asked (`Hooks.HubDefaultRules`), with a card that
  names every change (`Hooks.ThemeCards` on the new event `"hub:card"`).
- `check!(:theme_parts, …)` proves another extension's part; `test/support/outside_shop/theme.ex` is one.

## Gotchas

- A held import never changes. A second bundle with `import_id` makes a new row under a new id.
- The tests need the Tailwind binary: a publish compiles, and CI keeps it in a cache.
- A template with Elixir in it (`{@x |> f()}`) is blocked for an agent by the core. A person copies that row.
- `site_id` is stripped from a master's rows with `Compare.bare/2` before two rows are compared.
- One call of the hub takes 1 MiB, so the bundle's own limit is under it (`call_bytes`).
