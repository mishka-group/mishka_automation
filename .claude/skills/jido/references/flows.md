# Flows

Use a Flow when the order, data transfer, or control path between Actions
is part of the contract. A Flow module uses `Jido.Flow` to declare a graph.
It can run through `Jido.Exec.run/4`, handle an Agent route, or be a Step
target in another Flow. A single operation usually needs only an Action.

## Build the graph

1. Declare input and output schemas. Give each `step` a name and an Action
   target. Use a named Action for reuse or Catalog lookup. Use an inline
   Action for small logic that belongs to the Flow module.
2. Use `input(:key)` for caller input and `result("step", :key)` for another
   step's output. A result reference creates a dependency. Use `needs:` for
   an order requirement without data transfer. The order of lines creates
   no dependency.
3. Declare `output` last. Select an output shape that suits the caller. For an
   Agent route, decide which part becomes state or a reply.
4. Run the graph through Exec before routing a Signal to it. Test the output
   and the failure path. Add a supervised check if the goal depends on a
   commit, a managed wait, or post-commit effects.

## Choose a component only when the goal needs it

| Need | Component |
| --- | --- |
| Call one Action or child Flow | `step` |
| Select a path from input or an earlier result | [`choice`](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flows/flow-choices.md), with a fallback |
| Apply an Action to each item, accumulate a result, or run different independent calls | [`map`, `reduce`, or `parallel`](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flows/flow-collections.md) |
| Repeat work with explicit state and a bound | [`iterate`](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flows/flow-iterate-state.md) |
| Select a target during execution or start a successor Turn | [`invoke` or `handoff`](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flows/dynamic-flows.md). Check the execution host's support. |
| Wait for time, an input, or a selection | `timer`, `await`, or `selection`. Use a compatible execution host. Check how it resumes the wait. |

In beta.3, `Jido.Exec.run/4` supports finite direct execution and rejects
wait components. For recovery across process loss, use
[durable execution](composition.md) and verify the persistence adapter.
Independent steps can run concurrently. If they can fail or repeat, check
how the caller handles partial work. A failed Flow cannot undo I/O that an
Action already performed.

Start with the [two-step ticket example](../examples/triage/README.md).
Open the upstream guide only when the graph needs more detail.
[Flow components](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flows/flows.md)
and [Flow waits](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/flow-runtime/flow-waits.md).
