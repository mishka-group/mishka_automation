# MishkaAutomation

Workflows, durable runs, human decisions, AI agents and an MCP hub for
[Mishka CMS](https://github.com/mishka-group/mishka_cms), as an extension.

A person builds a workflow on a canvas from ready-made steps. It starts by hand, on a schedule, by a
webhook or by something that happens in the CMS, survives a restart, and waits for a person wherever
its autonomy level asks for one.

## Installation

The package is not on [Hex](https://hex.pm) yet. Until then, add it from GitHub to the `mix.exs` of
your Mishka CMS:

```elixir
def deps do
  [
    {:mishka_automation, github: "mishka-group/mishka_automation"}
  ]
end
```

The guides in `docs/artifacts/guides` show every section of the admin, in reading order.

## Tools on the server

Knowledge reads a PDF through Poppler's `pdftotext`, found on the server's `PATH` (or the
`command` of `MishkaAutomation.Knowledge.Parser.Pdf` in the app env). Install it where the CMS
runs:

```sh
brew install poppler              # macOS
apt-get install -y poppler-utils  # Debian and Ubuntu, a Docker image too
apk add poppler-utils             # Alpine
```

Without it a PDF is kept but not read, its capture says what to install, and Settings, Knowledge,
"Reading files" shows PDF as Off. Every other format needs nothing more.

## Queues

Automation's jobs run on its own Oban queues, which the CMS adds to its Oban config by itself:

- `automation`: ticks, wait expiries, alerts, exports, signal delivery and every scheduler job
- `automation_runs`: a run's steps
- `automation_branches`: a group's branches
- `automation_calls`: a run or a branch while its step waits for a model, such as an agent that thinks
- `knowledge_index`, `knowledge_capture`, `knowledge_embed` and `knowledge_eval`: Knowledge's notes,
  sources, search by meaning and eval suites

A slow step can only slow other steps, never the engine's clock, and an agent that waits for its model holds
no place of a step that does work. Settings, Limits has the numbers:

| Limit | Unless set | Where |
|---|---|---|
| Steps at once on a site, those that do work | 4 | the site, or All sites |
| Model calls at once on a site | 20 | the site, or All sites |
| Model calls at once on each server | 50 | All sites, a master |

**How many a server carries.** A call that is out takes up to 4 MB of memory and no database connection, but each
turn of an agent asks the database about 160 things around it. So go by the database's `pool_size`: 10 calls a connection
run well (100 with a pool of 10), and the page warns past 20. For more, raise `pool_size` too. The new limit
holds at once, on every server.

**Many at the same moment,** as after a deploy, begin one after another: twice `pool_size` a second, so pages and
other runs stay fast. An agent alone never waits. A developer may set another number:

```elixir
config :mishka_automation, engine: [call_starts_per_second: 40]
```

**At a deploy** a model call gets all the time Oban gives its jobs, less two seconds, to answer. One that is cut
is asked again by the next server, and the run says so ([docs/when-a-step-runs-twice.md](docs/when-a-step-runs-twice.md)).

**A model server of your own, inside your network,** answers at most 8 calls of a server at a time, whatever the limits say
([#429](https://github.com/mishka-group/mishka_automation/issues/429)). A public provider has no such bound.

See `MishkaAutomation.Engine`, "Queues".
