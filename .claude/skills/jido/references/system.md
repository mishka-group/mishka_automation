# How Jido fits together

Start with one real request. For example, a help desk must receive a ticket,
assign a priority, save the last result, and tell the caller the priority.

```text
Caller → Signal → Agent route → Action or Flow → proposed state and Directives
                                       AgentServer → commit → effects
```

| Part | What it owns | Help desk example |
| --- | --- | --- |
| [Signal](signals.md) | An envelope for a command or event. It gives the receiver a type, source, ID, and data. | `ticket.submitted` carries the ticket subject. |
| [Agent definition](author.md) | The state schema, routes, and optional composition rules. An instance pairs the definition with an ID and current state. | The desk keeps the last subject and priority. |
| Route | The link between an input Signal and its handler. It can select the output that becomes state or a reply. | `ticket.submitted` selects the triage Flow. |
| [Action](actions.md) | One operation with a checked input and output. | Trim the subject or assign the priority. |
| [Flow](flows.md) | A graph of Actions. It specifies how outputs become inputs and how work branches or repeats. | Classify the subject after normalization. |
| [Turn](run.md) | One evaluation of one Signal against the current agent value. | Produce a candidate desk state and a reply. |
| Directive | Work the live runtime can do after commit, such as delivery to another agent. | A reply Directive describes the answer for the caller. The beta.3 live result carries the reply in `TurnResult.reply`. |
| AgentServer | The supervised activation that accepts Signals, commits state, and runs runtime effects. | Commit the priority and return the Turn result. |

## Choose the starting point

1. Use a plain Elixir function for application logic with a direct caller.
2. Use an Action if Jido must validate and run the operation, route to it, or
   reuse it in a Flow.
3. Add a Flow when several operations need an explicit data or control graph.
4. Add an Agent when incoming Signals need routing, state across Turns, or
   runtime-managed effects. Start with a value. Add an AgentServer if the
   request needs a live, supervised activation.
5. Add persistence when state or work must survive the loss of a process.
   Use [system design options](composition.md) for these choices.

The [ticket example](../examples/triage/README.md) lets you check the Action,
Flow, agent value, and supervised Turn with the same input. See the
[versioned execution model](https://github.com/agentjido/jido/blob/v3.0.0-beta.3/guides/core-concepts/signal-to-effects.md).
