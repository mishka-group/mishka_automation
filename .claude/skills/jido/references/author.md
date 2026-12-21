# Author an agent

Choose the form from the intended owner of the definition. The runnable
[counter example](../examples/counter/README.md) uses the same state schema,
Action, and route for each form. It is pinned to Jido `3.0.0-beta.3`. Check
the target version's source and docs for API differences.

| Form | Authoring path |
| --- | --- |
| DSL | Define a module with `use Jido.Agent`, then declare `state` and `routes`. The module exposes its validated value through `definition/0`. |
| Elixir Map | Build an explicit map with a name, schema, and route handler. Use `Jido.Agent.define/1` for tagged validation results. Use the bang form for a fixed local definition that should fail at startup when invalid. |
| JSON | Store a versioned `jido.agent.definition` document. Use `Jido.Codec.decode_json/2` with `codec: Jido.Agent.Codec` and a trusted, scoped `Jido.Catalog`. Use `Jido.Codec.encode_json/2` to produce a reference document from a checked definition. |

Declare the required state and defaults. Specify which Signal type calls which
Action or Flow. Give Action inputs explicit schemas and preserve the state
contract when projecting results.

A definition has no instance ID or live state. Instantiate it in a separate
step. Use the application's persistence boundary when the goal is to
restore live state after a restart.

## Check a stored definition

A host can store a definition from code as a reference document. Register
the schema and each referenced target under a stable ID and version in the
host's trusted catalog. Include any Plugin options that the codec stores as
references. Apply host policy before loading or running an external document.
Check that the host can save the definition to an empty store and load it
again after restart.

For a Jidoka host that supports adoption through `agents/0`, keep the
stored Agent ID and use an equivalent executable definition in code.
Test with a copy of the stored definition and run history. Start the
declaring supervisor and verify the new owned revision, the original
Agent Address, and old run access. Check that a conflicting definition
or a different code owner fails startup before you migrate production data.
