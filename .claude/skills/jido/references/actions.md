# Actions

Use an Action for one operation that Jido must call with a stable contract.
The same Action can run directly through Exec, serve an Agent route, or run
as a step in a Flow.

1. Use `Jido.Action` and give it a name. Declare the input `schema` and the
   `output_schema`. Use Joi schemas to make types, defaults, and limits clear.
2. Implement `run/2`. Its first argument is the input. Its second argument
   is the execution context. Keep business inputs explicit. Use context for
   execution data such as an injected service or the state at the start of
   an Agent Turn. A standalone caller must supply any context it needs.
3. Return `{:ok, result}` or `{:error, reason}`. Check the target version
   before using effect or output envelopes. For an Agent route, decide how
   the handler output becomes the complete next state and a possible reply.
4. Test through `Jido.Exec.run/4`. This checks schema validation, defaults,
   and the result contract. Call `run/2` directly when the test only needs
   the function body. Include invalid input and a failure that matters to
   the caller.

Keep an Action deterministic when possible. If an Action performs I/O, a
later Turn failure can leave that work in place. If work must start after a
live commit, return a Directive and test it through the server. If an external
operation can be retried, check whether the recipient can apply it once.

The [ticket example](../examples/triage/README.md) uses `Normalize` and
`Classify`. The [versioned Action guide](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/actions/actions.md)
covers return values, effects, and execution policy.
