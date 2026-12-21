---
name: jido
description: "Build, run, test, and maintain Jido v3+ agents in Elixir. Use for DSL, Map, or JSON definitions, Actions, Signals, Flows, supervised execution, integration with Phoenix or embedded Jidoka, and Jido doctor checks."
metadata:
  version: "0.8.0"
  schema: kata.skill/v1
  subject: software-engineering
  practice: build
  object: jido-agent
  profile: bounded-execution
  authority: local-write
  consumes: "jido-codebase, work-request"
  produces: "verified-agent, implementation-assessment"
  language: elixir
---

# Jido

Use `$jido <goal>` to build or maintain Jido agents in Elixir.

**Outcome:** A checked Jido implementation or a read-only assessment with
evidence and a proposed change.

**Done:** The result meets the scoped contract. Run the checks that establish
the required behavior and report any verification limits.

Use **Understand → Write → Verify**. Read only the guides that the goal
requires. For a read-only, explanation, plan, or check request, skip Write.
Preserve the target worktree and live systems. Use an isolated copy for
checks that need build output or execute project code. Report checks you
cannot run.

- `$jido doctor` runs the [installation check](references/doctor.md).
- `$jido help` shows three starting requests for explaining a primitive,
  building a first agent, and checking an installation. `$jido help advanced`
  shows the full guide table. Both requests return help.
- Bare `$jido` uses a clear goal from the conversation. If there is no goal,
  show the goal form and ask for one. Use [Start a project](references/start.md)
  when the user requests a new project.

## Understand

1. Identify the Mix application, Elixir and OTP versions, installed or locked
   Jido version, and project rules. Use the target version's source and docs.
   For an embedded agent, check the host's lockfile and the code that submits
   the Turn.
   The bundled examples use consolidated Jido `3.0.0-beta.3`. For a v2
   installation, report the version and identify any upgrade as separate work.
2. Identify who sends the input, what state changes, what result the caller
   needs, and who owns each effect. For a new design or a question about which
   primitive to use, read [How Jido fits together](references/system.md).
3. Select the smallest approach that meets the goal. Read the applicable
   guide before writing code.

| Goal | Guide |
| --- | --- |
| Perform one unit of work with a checked input and output | [Actions](references/actions.md) |
| Describe input, route messages, or choose how to deliver them | [Signals and routes](references/signals.md) |
| Connect work in one Turn with steps, branches, or collections | [Flows](references/flows.md) |
| Define an agent in DSL, Elixir Map, or JSON, or adopt a stored definition in code | [Agent definitions](references/author.md) |
| Build or migrate a Phoenix app with core Jido or embedded Jidoka | [Phoenix and Jidoka](references/phoenix.md) |
| Run a Turn, supervise an agent, check an effect, or read saved runs | [Execution and checks](references/run.md) |
| Share behavior, connect agents, recover work, or use a model | [System design options](references/composition.md) |
| Add a capability from a separate package or connect to an external service | [Package index](references/packages.md) |

## Write

Keep state changes explicit. Use the requested definition form. Prefer DSL
for checked-in application source when the project has no convention. Start
with one Action and one route when they meet the goal. Use Directives for
effects that must start after a live Turn commits. Keep dependency changes,
external calls, and deployment within the authority of the request.

## Verify

Read [Execution and checks](references/run.md). Verify a Turn on an agent
value first. Add a supervised check when the goal depends on commit,
delivery, or lifecycle. When a host submits the Turn, use local fixtures to
test through the host entry point. Use the [counter](examples/counter/README.md)
for the three definition forms and [ticket triage](examples/triage/README.md)
for a Signal that runs a Flow, changes state, and returns a reply.

Fix failures caused by the change and repeat the affected checks. Report
the version, commands, observed result, and any remaining blocker.
