# MishkaAutomation

**TODO: Add description**

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `mishka_automation` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:mishka_automation, "~> 0.1.0"}
  ]
end
```

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at <https://hexdocs.pm/mishka_automation>.


## Queues

Automation's jobs run on three Oban queues, which the CMS adds to its own Oban config:
`automation` (ticks, wait expiries, alerts, exports, signal delivery and every scheduler job),
`automation_runs` (a run's steps) and `automation_branches` (a group's branches). A slow step can
only slow other steps, never the engine's clock, and one site runs at most its "steps at once"
(4 by default, on the site's limits page). See `MishkaAutomation.Engine`, "Queues".
