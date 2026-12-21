# Signals and routes

A Signal tells a receiver what happened or what work a caller requests.
The envelope carries an ID, type, source, data, and optional context. Choose
a stable type such as `ticket.submitted`. Keep the business data in `data`.

| Need | Use |
| --- | --- |
| Build a local Signal with a known payload | `Jido.Signal.new/3` checks the envelope. Use a module with `use Jido.Signal` to check a reusable payload schema. |
| Accept a Signal from an external producer | Authenticate the producer, check permission, and validate the envelope and data. Use a scoped `Jido.Signal.Catalog` where the target version supports it. |
| Send to one live agent | Use `AgentServer.call/3` for a Turn result or `cast/3` for best-effort submission. Use the instance's Address API when the caller needs a stable address across activations. |
| Notify several consumers | Use a Signal bus or a dispatch adapter selected for the delivery scope. Check delivery, replay, and acknowledgement rules for that adapter. |

An Agent route selects an Action or Flow for a Signal type. Use an exact
type first. If you need broader patterns, test which route wins. Specify
payload defaults, state and reply selectors, and the fate of unmatched
input. Use a transform when the job is to produce a new Signal. Use a
forward when the existing Signal must go to a named topology member or
parent. See the [versioned routing guide](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/agents/build-agent-routes.livemd).

Test a matching Signal, invalid data, and an unmatched type. For a live
caller, check the Turn status and any reply. Treat a timeout as an unknown
outcome until the caller can confirm what happened. Check durable delivery
and duplicates only if your design uses those paths.

See the [ticket example](../examples/triage/README.md) for a typed Signal
and the [versioned Signal boundaries](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/signals/signal-boundaries.md)
for validation and adapter details.
