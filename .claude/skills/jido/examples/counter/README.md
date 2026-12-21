# Counter agent in DSL, Map, and JSON

The three definitions use one Action, one integer counter, and the
`counter.add` Signal. The [Elixir source](counter.exs) declares the DSL and
the Map separately, then decodes the [JSON definition](counter.json) through
an explicit catalog. The catalog registers the module, schema, and Action.
The Map and JSON use the same module identity as the DSL to make the
definitions comparable.

## Run

Use a throwaway Mix project with `{:jido, "== 3.0.0-beta.3"}` in its
dependencies. From its root, run:

```sh
mix deps.get
mix run /path/to/counter/counter_test.exs
```

The [ExUnit checks](counter_test.exs) compare the definitions, run each one
as an agent value and under supervision, and check invalid input and unknown
catalog references. The supervised test stops its named Jido instance.
The example requires no model credentials or external services.
