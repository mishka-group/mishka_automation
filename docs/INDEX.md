# Mishka Automation: handbook index

Short pages for people and agents. Each one stands on its own, names the file it describes, and says
whether it is current.

| Page | Holds | Status |
|---|---|---|
| [../AGENTS.md](../AGENTS.md) | the agent rules: hard rules, the loop, testing, PRs | current |
| [STRUCTURE.md](STRUCTURE.md) | all our repos and what each is for, and the tree of this one | current |
| [principles/README.md](principles/README.md) | how we write Elixir in any project, one topic a page | current |
| [contracts.md](contracts.md) | fixed shapes: task report, commit, PR, issue, handoff | current |
| [guardrails.md](guardrails.md) | every check, the tool that runs it and what it catches | current |
| [agents/domain.md](agents/domain.md), [agents/issue-tracker.md](agents/issue-tracker.md), [agents/triage-labels.md](agents/triage-labels.md) | how agents read the domain docs, the issue tracker and its labels | current |
| [agents/jido.md](agents/jido.md) | where to read Jido 3, ash_jido and Ash AI, and how to fetch their source | current |
| [agents/extension-wiring.md](agents/extension-wiring.md) | how the extension joins the CMS: application plugins, routes, sidebar, install, admin pages | current |
| [agents/working.md](agents/working.md) | the CMS host, working beside other agents, a browser check, which shipped code to copy, how a gap is kept | current |
| [the `mishka-localize-image` skill](../.claude/skills/mishka-localize-image/SKILL.md) | languages and pictures: which call of the core, Localize, localize_web and Image, and how to test it | current |
| [agents/words.md](agents/words.md) | every word a person reads: gettext the CMS's way | current |
| [agents/generators.md](agents/generators.md) | which Igniter task makes what, macros and Spark DSLs, a library's usage rules | current |
| [agents/usage-rules.md](agents/usage-rules.md) | a link to the usage rules of every library, written by `mix usage_rules.sync` | generated |
| [agents/admin-pages.md](agents/admin-pages.md) | how an admin page, its table, its form and its live topics are built | current |
| [agents/ash.md](agents/ash.md) | what we use of the Ash ecosystem, and why not yet | current |
| [ecosystem.md](ecosystem.md) | which Mishka, Ash and Jido libraries to look at first, what is inside Jido 3 already, and how another author's library is suggested | current |
| [agents/insider.md](agents/insider.md) | watching a running dev node: slow requests, stalled runs, error signatures | current |
| [agents/recon.md](agents/recon.md) | one question to a running node, the calls of a function | current |
| [agents/debugging-tools.md](agents/debugging-tools.md) | which tool for which problem: insider, recon, PhoenixReplay, LiveDebugger, Argus | current |
| [agents/testing.md](agents/testing.md) | the test structure each feature brings, the models to copy, and keeping tests fast | current |
| [when-a-step-runs-twice.md](when-a-step-runs-twice.md) | for a workflow's author and a step type's: when a step runs again, what each step does then (`repeat`), the key a receiver must honour, the HTTP Receiver setting and three safe patterns | current |
| [plugin-in-one-page.md](plugin-in-one-page.md) | for a plugin's author: a whole extension on one page (an action, a step type, a template, eval cases, an Overview block, one question to a model), each part the code of the test extension `OutsideShop` | current |
| [testing-plugins.md](testing-plugins.md) | for a plugin's author: testing a step type, an AI step type, a trigger type, a model provider or any kind with Automation's test kit; every plugin point, what it is handed and answers, and its probe test | current |
| [mcp-hub.md](mcp-hub.md) | the MCP hub in short: what it is, making an MCP and a key, connecting a client, what limits an agent, where the gaps are | current |
| [mcp-hub-by-hand.md](mcp-hub-by-hand.md) | testing "Add a server" of the MCP hub by hand: a made-up shop and a made-up MCP server (`scripts/outside_shop.py`, `scripts/outside_mcp.py`), how to start them, what to press, how to make them fail | current |
| [hub-plugins.md](hub-plugins.md) | for a plugin's author: extending the MCP hub (tools, groups, checks, call sinks, sign-ins, outside server kinds, page parts) with a hook each and the test kit that proves it | current |
| [ai.md](ai.md) | AI: a site's model providers, keys, models and jobs as rows, the model call, budgets and holds, the five AI steps, skills, conformance, the steps in the Builder, what a run cost, `MishkaAutomation.ask/1`, and how an extension adds a step type, a provider, a job or a rule on every call | current through #294, and the judge of #333; what is not built is at its end |
| [knowledge.md](knowledge.md) | Knowledge (memory and search): the research behind it, the pipeline and its plugin kinds, search as the reader, permissions, freshness, evals, the SDK, scale; build order in #228 | current through #244; scale (#245) and later stages plan |
| [knowledge-board-check.md](knowledge-board-check.md) | every element of the Knowledge and Note boards, its state before the check of 2026-12-20, what was built and the test that proves it; what waits on a later stage | current |
| [knowledge-plugins.md](knowledge-plugins.md) | for a plugin's author: extending Knowledge (linked and capturing sources, parsers, cut rules, enrichers, embedders, search arms, rerankers, memory systems, eval cases, the moments) with a tested hook each, its telemetry and the test kit that proves it | current |
| [evals-plugins.md](evals-plugins.md) | for a plugin's author: an eval suite of a part of your own, a check, a report and a gate, each with a tested example and the test kit that proves it | current |
| [coding.md](coding.md) | coding agents: who does what, the four kinds of plugin, the settings, the checks of what an agent hands in, what passes between a site and a machine, the pages, what is built and what is not | current |
| [bots.md](bots.md) | bots: from a message to an answer with its sources, who does what, permissions, what is not built | current |
| [channels.md](channels.md) | chats: how a chat platform joins Automation, who does what, its callbacks, the pages' addresses and permissions, what is built and what is not | current |
| [receipts.md](receipts.md) | receipts: what the CMS itself verified of a change, how to read one, act on one (alert, workflow, check), show its record and assert it in a test; every event and telemetry | current |
| [knowledge-security-review.md](knowledge-security-review.md) | Knowledge's security review (#246): each fence (site, project, personal, linked records, keys, held notes, fetches, plugins, secrets in logs), its answer and the test that holds it, the findings | current |
| [ai-security-review.md](ai-security-review.md) | the AI part's security review (#269): a key's path, a prompt's path, what a tool may reach, text from outside, money, sites and `ask/1`, each fence with the test that holds it, the findings | current |
| [hub-security-review.md](hub-security-review.md) | the MCP hub's security review of the whole CMS surface (#205): each question, its answer and the test that holds it, the tenant fences, the findings | current |
| [agents/guarded-struct.md](agents/guarded-struct.md) | how every struct is declared: the feature for each shape, nested, in Ash | current |
| [../REVIEW.md](../REVIEW.md) | what a reviewer reports, and what it skips | current |
| [../FRICTION.md](../FRICTION.md) | the guesses log and what catches each one now | current |
| [../GLOSSARY.md](../GLOSSARY.md) | the words this project uses | current |
| [adr/](adr/), [adr/adr-template.md](adr/adr-template.md) | one decision per file, and the template of a new one | current |
| [handoffs/](handoffs/), [handoffs/README.md](handoffs/README.md) | one file per finished task; the newest is the handoff; how one is written | current |
| [artifacts/](artifacts/README.md) | illustrated guides, one folder per slug; optional reading | current |
| [artifacts/guides/01-workflows/](artifacts/guides/01-workflows/index.html) | slug workflows: the Workflows page for a CMS admin on the first day, with a developer part in each section | current |
| [artifacts/guides/02-editor/](artifacts/guides/02-editor/index.html) | slug editor: the workflow builder for a CMS admin on the first day, with a developer part in each section | current |
| [artifacts/guides/03-starts/](artifacts/guides/03-starts/index.html) | slug starts: how a workflow starts, for a CMS admin on the first day, with a developer part in each section | current |
| [artifacts/guides/04-steps/](artifacts/guides/04-steps/index.html) | slug steps: every step of the workflow editor, for a CMS admin on the first day, with a developer part in each | current |
| [artifacts/guides/05-runs/](artifacts/guides/05-runs/index.html) | slug runs: the list of runs and the page of one run, for a CMS admin on the first day, with a developer part in each | current |
| [artifacts/guides/06-decisions/](artifacts/guides/06-decisions/index.html) | slug decisions: the Decisions page and its cards, for a CMS admin on the first day, with a developer part in each | current |
| [artifacts/guides/07-templates/](artifacts/guides/07-templates/index.html) | slug templates: the Templates page, every built-in template and saving your own, for a CMS admin on the first day, with a developer part in each | current |
| [artifacts/guides/08-settings/](artifacts/guides/08-settings/index.html) | slug settings: the Settings page, every part and every setting in one searchable table, for a CMS admin on the first day, with a developer part in each; Models, Connections and Channels are described from the code, not pictured | current |
| [artifacts/guides/09-library/](artifacts/guides/09-library/index.html) | slug library: the Library page, its step types, tools and skills, every tool in one searchable table, the rules on tools, and one story with two real runs, for a CMS admin on the first day, with a developer part in each | current |
| [artifacts/guides/10-autonomy-levels/](artifacts/guides/10-autonomy-levels/index.html) | slug autonomy-levels: the Autonomy levels page, for a CMS admin on the first day, with a developer part in every section | current |
| [artifacts/guides/11-checks/](artifacts/guides/11-checks/index.html) | slug checks: the Checks and learning page, for a CMS admin on the first day, with a developer part in every section | current |
| [artifacts/guides/12-evals/](artifacts/guides/12-evals/index.html) | slug evals: the Evals pages, tests for the answers of an AI, for a CMS admin on the first day, with a developer part in every section | current |
| [artifacts/guides/13-knowledge/](artifacts/guides/13-knowledge/index.html) | slug knowledge: the Knowledge pages, notes that workflows search, for a CMS admin on the first day, with a developer part in every section | current |
| [artifacts/guides/14-projects/](artifacts/guides/14-projects/index.html) | slug projects: the Projects page, groups of workflows with their own people, for a CMS admin on the first day, with a developer part | current |
| [artifacts/guides/15-people/](artifacts/guides/15-people/index.html) | slug people: the People page, who may do what, for a CMS admin on the first day, with a developer part | current |
| [artifacts/guides/16-control-room/](artifacts/guides/16-control-room/index.html) | slug control-room: the Control room, what runs now and how to stop it, for a CMS admin on the first day, with a developer part | current |
| [artifacts/guides/17-mcp-hub/](artifacts/guides/17-mcp-hub/index.html) | slug mcp-hub: the MCP hub, how an outside AI agent connects, its MCPs, rules, keys and servers, for a CMS admin on the first day, with a developer part | current |
| [artifacts/guides/18-coding-agents/](artifacts/guides/18-coding-agents/index.html) | slug coding-agents: coding agents, from an issue to a draft pull request on a paired machine, for a CMS admin on the first day, with a developer part | current |
| [artifacts/guides/19-overview/](artifacts/guides/19-overview/index.html) | slug overview: the Overview, the first page of Automation, every number and block, one morning story and the map of all guides with a ten-minute path | current |
| [artifacts/archive/automation-test-guide/](artifacts/archive/automation-test-guide/index.html) | slug automation-test-guide, old, kept for reference: test every page that is not AI, step by step, as master and site admin | current |
| [artifacts/archive/mcp-hub-real-agent-test/](artifacts/archive/mcp-hub-real-agent-test/index.html) | slug mcp-hub-real-agent-test, old, kept for reference: an illustrated first-time guide to the MCP hub, each step on a marked screenshot, then a short real-agent (Claude Code) checklist with Pass/Broken marks and a copyable report | current |
| [artifacts/archive/mcp-hub-guide/](artifacts/archive/mcp-hub-guide/index.html) | slug mcp-hub-guide, old, kept for reference: an illustrated first-day guide to the MCP hub, section by section | current |
| [artifacts/archive/workflow-builder-guide/](artifacts/archive/workflow-builder-guide/index.html) | slug workflow-builder-guide, old, kept for reference: the first guide to the workflow builder | current |
| [artifacts/archive/ai-steps-guide/](artifacts/archive/ai-steps-guide/index.html) | slug ai-steps-guide, old, kept for reference: the first guide to the AI steps | current |
| [artifacts/archive/knowledge-guide/](artifacts/archive/knowledge-guide/index.html) | slug knowledge-guide, old, kept for reference: an illustrated first-day guide to Knowledge and one note, section by section | current |
| [artifacts/archive/knowledge-developer-guide/](artifacts/archive/knowledge-developer-guide/index.html) | slug knowledge-developer-guide, old, kept for reference: an illustrated, interactive developer guide to Knowledge with 53 marked screenshots: pipeline, types, search, vector model, evals, workflow and sandbox, agent test over the MCP hub, plugin points with code, a try-it checklist and the known gaps | current |
