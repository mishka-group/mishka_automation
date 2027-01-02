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

Then `mix mishka_automation.install` adds the line `{:mdex_native, "~> 0.5"}`, the fast parser of Markdown. A site that
has Automation already adds it by hand; without it the server writes at its start that the pure Elixir one reads. It has a ready-made binary for
Linux, macOS, FreeBSD and Windows. On any other server leave it out (`--pure`): the pure Elixir parser, which is always there,
reads the same about six times slower. With both, `:native` or `:pure` picks one:

```elixir
config :mishka_automation, MishkaAutomation.Markdown, parser: :auto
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

**How many a server carries.** As shipped one site has 20 calls out at most, and a server 50 for all its sites. Set the
server to 20 too when its processor is often full. Count 10 calls for each
connection of the database's `pool_size` (100 with a pool of 10), and about 5 MB of memory for each (3 to 4.5 measured):
50 calls are 0.25 GB, 100 are 0.5 GB, 500 are 2.5 GB. Settings warns past 20 a connection; for more, raise `pool_size` too.
The new limit holds at once, on every server.

**Agents no longer hold back other runs:** beside 500 agents on one server a run of one step took 0.15 s at most, on a quiet
machine. On a machine whose processor is already full every run is slow, with or without agents. Measured there, 60 runs of
one step, one a second (3 to 7 programs in line for each core):

| Calls out on the server | 95 of 100 runs took at most |
|---|---|
| None | 0.84 s |
| 20 | 0.74 s, and 30 of the 50 agents waited in line |
| 50 | 1.26 s |

50 was to stay within one and a half times the run with no agent, and did so only just: 1,257 ms against 1,258, in 63 runs.

**Many at the same moment,** as after a deploy, begin one after another: 20 turns a second with a pool of 10, two for each
connection. Counted in any one second 21 to 27 begin, 29 on a busy machine. The last of 500 begins within 30 seconds, and 99 in
100 of them are out together. That is meant: it keeps the pages and other runs fast. An agent alone never waits. A
developer may set another number:

```elixir
config :mishka_automation, engine: [call_starts_per_second: 40]
```

**At a deploy with one server** nothing runs while it stops, up to 13 seconds when calls are out: a call gets all the time
Oban gives its jobs, less two seconds, to answer. One that is cut is asked again and may be paid twice, and the run says so on that
turn. Two servers that take turns, or a longer grace, avoid it
([docs/when-a-step-runs-twice.md](docs/when-a-step-runs-twice.md)).

**A model server of your own, inside your network,** carries 8 calls of a server at once for now, whatever the limits say
([#429](https://github.com/mishka-group/mishka_automation/issues/429)). A public provider has no such bound.

See `MishkaAutomation.Engine`, "Queues".
