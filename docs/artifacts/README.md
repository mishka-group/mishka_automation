# Artifacts

Illustrated guides that people and agents may read. Reading them is optional: no task depends on one.

```
docs/artifacts/guides/<NN>-<section>/   the new format, one folder per section, numbered in reading order
docs/artifacts/guides/index.html        the start page: every guide in its order
docs/artifacts/archive/<slug>/     old pages, kept for reference
docs/artifacts/<slug>/             older guides, until the new guide of their section is ready
```

Each is one self-contained `index.html`, with inline CSS and no outside scripts or fonts, and its screenshots as `.webp` beside it.

Every artifact is listed in [../INDEX.md](../INDEX.md) with its slug. Every label and behaviour in a guide comes from the running app or from `lib/`; what does not match is listed in the guide's "Known gaps".

## The rules of the folders

- One guide per section, under `guides/`. Its number is its place in the reading order, for a person who is new: 01 is read first, and each guide links the one before and the one after.
- An old guide moves to `archive/` only once its new one is ready.
- The words and pictures of an old guide are checked again before the new one uses them.

## Guides

Every section of the admin menu but Bots has its guide. A new section gets the next number.

| Slug | Holds |
|---|---|
| [workflows](guides/01-workflows/index.html) | Workflows for a CMS admin on the first day: two tours with numbered pointers, one example done from nothing to a run, a real example in every section, and a closed "For developers" part in each |
| [editor](guides/02-editor/index.html) | the workflow builder for a CMS admin on the first day: two tours with numbered pointers, one workflow changed and published step by step, every step of the Library, Lua scripts, memory runs, and a closed "For developers" part |
| [starts](guides/03-starts/index.html) | how a workflow starts, for a CMS admin on the first day: by hand, a schedule, a CMS event before and after, a webhook, a signal, why nothing started, and a closed "For developers" part in each |
| [steps](guides/04-steps/index.html) | every step of the workflow editor, for a CMS admin on the first day: a finder, one table, each step with its settings, a real run and common mistakes, groups, conditions and loops, a bigger workflow, and closed "For developers" parts |
| [runs](guides/05-runs/index.html) | runs, for a CMS admin on the first day: a "My run…" finder, every state, the list, the page of one run, why a run stopped, answering, running again, stopping, waiting, private values and keeping, one story from a failed run to a good one, and closed "For developers" parts |
| [decisions](guides/06-decisions/index.html) | Decisions, for a CMS admin on the first day: a "My card…" finder, every card state, the page, one card at a time, every answer, who may answer, time and reminders, the settings, one story, and closed "For developers" parts |
| [templates](guides/07-templates/index.html) | Templates, for a CMS admin on the first day: an "I want to…" finder, the page, one template from top to bottom, a searchable table of all 28 built-in ones, five in depth with real runs (one with AI), the try, the Use window, one story to a second workflow from your own template, saving and managing your own, rights and other sites, a template from an extension, and closed "For developers" parts |
| [settings](guides/08-settings/index.html) | Settings, for a CMS admin on the first day: an "I want to…" finder, which value wins, the page and its switch, connections, models, limits, triggers, channels, plugins, the step pipeline, rights, the CMS Settings keys, 134 settings in one searchable table, one story with a real run, and closed "For developers" parts; Models, Connections and Channels are described from the code, not pictured |
| [library](guides/09-library/index.html) | the Library, for a CMS admin on the first day: an "I want to…" finder, the page and the editor's panel, one step type, one tool, a searchable table of every public extension's tools, skills with versions, giving both to an AI step, the rules on tools, one story with two real runs, rights, a tool, step type and skill from an extension, and closed "For developers" parts |
| [autonomy-levels](guides/10-autonomy-levels/index.html) | Autonomy levels and budgets, for a CMS admin on the first day: what each of the four levels asks before, asking to go up, raising and lowering, the list of things that are never allowed, money limits and where the money goes, one real story at level 1 |
| [checks](guides/11-checks/index.html) | Checks and learning, for a CMS admin on the first day: what a check is, check packs, findings and "known", a model as judge, lessons from refusals, prompt versions, checks on a step and on a run, one real story of a text its check held |
| [evals](guides/12-evals/index.html) | Evals, for a CMS admin on the first day: what an eval is and how it differs from a check, a normal test and a benchmark, writing a case, running a suite, reading a result, before a publish, night runs, trying another model, Safety, costs, one real story |
| [knowledge](guides/13-knowledge/index.html) | Knowledge, for a CMS admin on the first day: memories and notes, capture, sources and files, search by words and by meaning, sharing and its cards, the workflow steps and the AI step's memory, which rule wins, money, plugins, one real story |
| [projects](guides/14-projects/index.html) | Projects, for a CMS admin on the first day: what a project is and is not, the list, making and renaming, people and roles, its workflows, where else it shows (filters, memory, budget), deleting, General, which rule wins, a drawer card of your own, one real story |
| [people](guides/15-people/index.html) | People, for a CMS admin on the first day: the CMS permission, the project role and a workflow's level and which wins, the list and a person's page, giving, changing and taking back a role, who answers a card, a number and a tab of your own, one real story |
| [control-room](guides/16-control-room/index.html) | Control room, for a CMS admin on the first day: the live numbers and map, memory runs, the log, traces, alerts and export, what each kind of stop does to runs at work, waiting runs and new starts, what to do when something is red, one real story |
| [mcp-hub](guides/17-mcp-hub/index.html) | the MCP hub, for a CMS admin on the first day: an "I want to…" finder, connecting an outside AI agent, the ready MCPs and your own, rules, what asks a person first, trying a tool, keys and clients, servers, open to agents, scripts, who may do what, nine walks to check it with a real agent |
| [coding-agents](guides/18-coding-agents/index.html) | Coding agents, for a CMS admin on the first day: the agent, the runner, the box and the code host, pairing and machines, a new task, a task's stages and tabs, one real run to a draft pull request, the Coding agent step, the ready templates, protection, limits and rights |
| [overview](guides/19-overview/index.html) | Overview, the last guide, for a CMS admin on the first day: the six numbers, the floor, the pulse, waiting cards, lanes, the trust ladder, the month's money, which rule wins, one real morning, and the map of all the guides with a ten-minute path |

## How to make the next guide

The reader is a CMS admin whose English may be simple and who never saw the page. Short sentences, everyday words, "you". No jargon outside "For developers". Every label exactly as on the screen. `guides/01-workflows/` is the pattern to copy.

**The parts, in this order:** what the section is, with one everyday example and one picture; the "Your CMS address" field; the tour (a screenshot with numbered pointers and an arrow, Previous, Next, arrow keys, "3 of 9", the same text as a list); "Do it once with me" (one example from nothing to a result, each step with its picture, "You should see" and a tick box the browser keeps); one section for every part of the page, with no control left out; how it connects to its neighbours; questions, words and "Known gaps".

**Each section has its real example,** in the same place and look: a small story of an admin with a real need, 2 to 5 numbered steps with the exact labels, what they get, and its own picture. Do it on a running site with that data. Use one shop or blog and the same few invented people through the whole guide, so the stories follow each other.

**Arrows on the pictures.** Every picture of a "Do it once with me" step and of a real example has a red box and an arrow on exactly the thing to press, the same look as the tour. In a real example the numbers are those of the story's steps; in a step they give the order when there is more than one press. Keep their places as percentages of the picture, so they hold at every width and in the enlarged view. The words and the picture must show the same names, state and numbers.

**Each section ends with a closed "For developers" part** (`<details>`), always with the same five headings, in short lines:

1. **Built with:** a table, library, what it does *here*, where (the file). Only libraries that part really uses, checked in the code.
2. **The path of one press:** small boxes that wrap: button, event, action, policy, change, table, event sent, what the page shows.
3. **What is stored:** the row or map as a small code block, with the section's own example, read from a real row.
4. **Events and plugin points:** a table, event, when, what it gets, what it may answer. Then a short plugin where there is one. **Run it** with the test kit before you write it down, and say what the run showed.
5. **Why this way, and what could be better:** a "Good" list and a "Could be better" list, each point with its reason, and for the second the better way.

Before the first section, one closed "For developers: the whole picture": a drawing of the layers and a table of all the libraries with their job. Nothing is written in the first person, and nothing that was not proved: leave it out.

**Finding the way:** from 1100 px wide the list of parts stays at the left and marks the part being read; under that it opens from a "Contents" button.

**The scripts' idea** (throwaway, not kept here): drive your own headless Chrome over its debugging port; save each screenshot at twice the size with the positions of the things on it as percentages, so pointers sit on any width; make each GIF from a few frames with `ffmpeg` (palette, still picture first, play on press); turn the pictures into `.webp` with `cwebp`; build `index.html` from one content file, so words and layout change apart.

**Rules:** one self-contained `index.html`; at most 500 KB a GIF and 6 MB a folder; no person's real address, key, token, local path or private name in words or pictures (look at every picture); light and dark; widths 375, 768 and 1440 with no sideways scroll; every link answers; add the guide to the table above and to [../INDEX.md](../INDEX.md).

## Archive

| Slug | Holds |
|---|---|
| [automation-test-guide](archive/automation-test-guide/index.html) | a hands-on test of every page that is not AI, as master and as site admin, with Pass/Broken marks and a copyable report |
| [mcp-hub-real-agent-test](archive/mcp-hub-real-agent-test/index.html) | the MCP hub for a first-time visitor: 15 steps, each on a marked screenshot (find the hub, connect an agent, keys, clients and revoke, MCP cards, what an agent may do, rules, decision cards, an MCP of your own, open to agents, calls, a site admin's view), then a real-agent checklist with Pass/Broken marks and a copyable report |
| [mcp-hub-guide](archive/mcp-hub-guide/index.html) | the older illustrated guide to the MCP hub; `guides/17-mcp-hub/` took its place |
| [workflow-builder-guide](archive/workflow-builder-guide/index.html) | the first guide to the workflow builder; `guides/02-editor/` took its place |
| [ai-steps-guide](archive/ai-steps-guide/index.html) | the older illustrated guide to the AI steps (money, models, errors); `guides/04-steps/` took its place |
| [knowledge-guide](archive/knowledge-guide/index.html) | an illustrated first-day guide to Knowledge and one note: memories, Capture in five steps, sources, Find a note, scopes, sharing wider, what runs read, Settings, a master and a site admin, a phone; `guides/13-knowledge/` took its place |
| [knowledge-developer-guide](archive/knowledge-developer-guide/index.html) | an illustrated, interactive guide to Knowledge for a developer seeing it the first time: the pipeline, memory types and scopes, search and its score (with a score toy), the vector model from llm_db with a connection and the cost card, evals, Knowledge in a workflow with the sandbox and each step's input and output, testing from Claude Code over the MCP hub, ten plugin points with code and the test kit, a try-it checklist with a copyable report, and known gaps; 53 marked screenshots with numbered pointers; `guides/13-knowledge/` took its place |

A "Gap." callout in a guide links its GitHub issue and has a line in [../../TODO.md](../../TODO.md); the PR that fixes the gap removes both (see AGENTS.md, "Known gaps").
