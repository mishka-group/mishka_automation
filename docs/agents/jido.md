# Jido 3, ash_jido and Ash AI: where to read them

Jido 3 is a beta that moves every week, and Mishka Automation builds on it (ADR 0002). Code here
follows the source and the examples of the exact commits in `mix.lock`, never memory or older docs.

## Fetch and refresh the sources

`tmp/` is gitignored. Clone once, and pull before a task that touches Jido, ash_jido or Ash AI:

```bash
mkdir -p tmp/refs && cd tmp/refs
git clone https://github.com/agentjido/jido        # main = Jido 3
git clone https://github.com/agentjido/ash_jido    # release/v3 = ash_jido for Jido 3
git clone https://github.com/ash-project/ash_ai
git clone https://github.com/agentjido/skills      # the Jido Work System skills
```

```bash
cd tmp/refs/ash_jido && git fetch origin && git checkout release/v3
```

Then check out the commits `mix.lock` names, so what you read is what runs.

## What to read

| Need | Read |
|---|---|
| How Jido 3 is put together | `jido/README.md`, `jido/components.md` (every component and its boundary), `jido/docs/architecture/` |
| How to write it | `jido/examples/` (26 chapters, about 200 examples; start with `00_start_here`), `jido/guides/`, `jido/usage-rules.md` |
| Moving from Jido 2 | `jido/guides/reference/v2-to-v3-migration.md` |
| Actions, Flows, Signals | `examples/01_actions`, `02_flow_authoring`, `03_flow_execution`, `08_signals_and_messaging` |
| Durable runs, waits, resume | `examples/12_persistence`, `examples/13_durable_execution`; `Jido.Durable` in `components.md` |
| AI agents and reasoning | `examples/15_ai_agents` to `22_application_evaluation` (Jido AI is inside Jido 3) |
| Ash resources as Jido actions and agent state | ash_jido `release/v3`: `guides/`, `lib/ash_jido/`; the Ash-backed agent state is on the branch `feat/ash-row-agent-state` (`AshJido.State.DSL`, `guides/agent-state.md`), not merged yet |
| CMS tools, MCP, vectors | `ash_ai/README.md`, `ash_ai/documentation/`, `ash_ai/lib/ash_ai/mcp/` |

## Known facts (2026-11-30)

- `jido` 3.0.0-beta.3 is on Hex; main has moved past it. It is one package now: `jido_action`,
  `jido_signal` and `jido_ai` live inside it. It needs `zoi ~> 0.19` and `req_llm ~> 1.30`.
- `ash_jido` 3.0.0-beta.1 on Hex pins `zoi` 0.18.7 and the old split packages, so it cannot sit
  beside Jido 3. Its `release/v3` branch builds on Jido main at a pinned commit.
- A Hex package cannot depend on a Git dependency, so Mishka Automation cannot be published to
  Hex while it needs these Git pins (it is not released now).
