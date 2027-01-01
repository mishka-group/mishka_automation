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

Then `mix mishka_automation.install` adds `mdex_native`, the fast parser of Markdown. It has a ready-made binary for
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
- `knowledge_index`, `knowledge_capture`, `knowledge_embed` and `knowledge_eval`: Knowledge's notes,
  sources, search by meaning and eval suites

A slow step can
only slow other steps, never the engine's clock, and one site runs at most its "steps at once"
(4 by default, on the site's limits page). See `MishkaAutomation.Engine`, "Queues".
