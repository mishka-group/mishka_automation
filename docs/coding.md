# Coding agents

Claude Code, Codex and OpenCode take work from a site and do it on a machine that is not the CMS
(`MishkaAutomation.Coding`, [ADR 0059](adr/0059-the-site-decides-and-a-machine-only-works.md)).
**Built today:** the three kinds of plugin, the plugin with its switch and settings, the two shapes, the
live topic, the permissions and the pages' addresses. **Not built yet:** machines, tasks, the runner, the
checks and GitHub (#24).

```text
the site ── a signed envelope ──▶ the machine ▶ a box ▶ the agent ── tools ──▶ the hub of the site
the site ◀── a report: lines, turn, cost ── the machine
```

## Who does what

| | Does | Never |
|---|---|---|
| **The site** | makes the task and its branch, signs the work, runs the checks, asks a person, opens the pull request | runs a command of a repository, calls a machine |
| **The machine** | keeps its own keys, starts the agent in a box, pushes the branch | decides that a task passed |
| **The agent** | reads, reproduces, changes, commits on its branch, hands in | pushes, opens a pull request, answers its own question |

## The plugins

| Kind | Contract | Automation's own |
|---|---|---|
| `:coding_agents`, `"automation:coding:agents"` | `Coding.Agent`: the ways work reaches it, `:pull` and `:push`, and the lines that add the hub to it | Claude Code (both ways), Codex and OpenCode (`:pull`) |
| `:coding_boxes`, `"automation:coding:boxes"` | `Coding.Box`: whether untrusted work may run in it, and what is missing while no runner has it | container, gVisor, microVM |
| `:coding_hosts`, `"automation:coding:hosts"` | `Coding.Host`: repositories, the work of an issue, a commit's tree, a pull request, its checks | none yet |

The program that starts an agent or a box is the runner's, never the site's.

## The settings

On the page of the plugin, Settings, Plugins, Coding agents, for each site; `Coding.settings/1` reads them:
the sandbox by default (container), the fix rounds after a failed check (2, at most 5) and the hours a step
waits for a machine (2, at most 72). Off, the three pages say so and nothing takes work.

## What passes between a site and a machine

`Coding.Envelope` and `Coding.Report` name each field. Both sides are tested against the same files,
`test/fixtures/coding/envelope.json` and `report.json`: the envelope's body is a text, and the signature is
Ed25519 over exactly its bytes.

## The pages

| Address, under `/admin/dashboard/automation` | Page | Opens with |
|---|---|---|
| `/agents` | Coding agents (#40) | `automation:agents` |
| `/agents/jobs/:id` | One task (#70) | `automation:agents` |
| `/agents/machines/:id` | One machine (#71) | `automation:agents` |

`automation:agents:write` is for what changes something. They follow `MishkaAutomation.Topics.coding/1`. A
part that is not built is drawn pale with what it waits for (`MishkaAutomationWeb.Components.later/1`).
