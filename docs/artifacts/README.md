# Artifacts

Illustrated guides that people and agents may read. Reading them is optional: no task depends on one.

Each artifact is a folder named by its slug:

```
docs/artifacts/<slug>/index.html   one self-contained page, with inline CSS and no outside scripts or fonts
docs/artifacts/<slug>/images/      the screenshots it shows, as .webp
```

Every artifact is listed in [../INDEX.md](../INDEX.md) with its slug. Every label and behaviour in a guide comes from the running app or from `lib/`; what does not match is listed in the guide's "Known gaps".

| Slug | Holds |
|---|---|
| [workflow-builder-guide](workflow-builder-guide/index.html) | a step-by-step guide to every option of the workflow builder |
| [mcp-hub-guide](mcp-hub-guide/index.html) | an illustrated first-day guide to the MCP hub, section by section: connect an agent, keys, rules, made MCPs, clients, the Library, the builders' Assistant tab |
| [automation-test-guide](automation-test-guide/index.html) | a hands-on test of every page that is not AI, as master and as site admin, with Pass/Broken marks and a copyable report |
| [mcp-hub-real-agent-test](mcp-hub-real-agent-test/index.html) | the MCP hub for a first-time visitor: 15 steps, each on a marked screenshot (find the hub, connect an agent, keys, clients and revoke, MCP cards, what an agent may do, rules, decision cards, an MCP of your own, open to agents, calls, a site admin's view), then a real-agent checklist with Pass/Broken marks and a copyable report |
| [knowledge-guide](knowledge-guide/index.html) | an illustrated first-day guide to Knowledge and one note: memories, Capture in five steps, sources, Find a note, scopes, sharing wider, what runs read, Settings, a master and a site admin, a phone |
| [knowledge-developer-guide](knowledge-developer-guide/index.html) | an illustrated, interactive guide to Knowledge for a developer seeing it the first time: the pipeline, memory types and scopes, search and its score (with a score toy), the vector model from llm_db with a connection and the cost card, evals, Knowledge in a workflow with the sandbox and each step's input and output, testing from Claude Code over the MCP hub, ten plugin points with code and the test kit, a try-it checklist with a copyable report, and known gaps; 53 marked screenshots with numbered pointers |
| [ai-steps-guide](ai-steps-guide/index.html) | an illustrated guide to the AI steps for a site owner who does not program: from a web address to a draft blog post, connecting a model and the five jobs, Generate, Extract, Classify, Compare models and Agent with examples, the sandbox, answering cards, reading a run, budgets and costs, skills and Knowledge in short, a table of messages with what to do, and what is not there yet |

A "Gap." callout in a guide links its GitHub issue and has a line in [../../TODO.md](../../TODO.md); the PR that fixes the gap removes both (see AGENTS.md, "Known gaps").
