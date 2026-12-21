# 41. AI is one folder behind installer events, on ReqLLM and Ash AI

2026-12-21. #255, the plan on #18.

## Why

Automation's first version ran with no AI: every AI part of the pages was a sample. Stage 2 makes
them real (model providers, the jobs a step names, the calls, usage and budgets, the steps that
think). A site that never adds a key must keep working as before, a developer must be able to add
a provider Automation does not ship, and the AI code must not grow into the engine, the hub or
the pages, where a change to one model library would touch them all.

## The decision

1. **The AI code is one folder**, `lib/mishka_automation/ai/` (`MishkaAutomation.AI.*`). No module
   outside it names an AI module: the rest of Automation reaches it through installer events and
   the rows it keeps. `test/mishka_automation/ai/boundary_test.exs` reads every compiled module's
   atoms and fails on a new crossing; the plugin registry and the test kit are the only allowed
   ones.
2. **Kinds of provider and kinds of job are plugin kinds** on `"automation:models"` and
   `"automation:model_jobs"` (`MishkaAutomation.AI.Provider`, `MishkaAutomation.AI.Job`), like
   every other kind (`MishkaAutomation.Plugins`). The core's are five providers (Anthropic, OpenAI,
   Google, a model on your server, another compatible address) and five jobs (Default, Fast and
   cheap, Writing, Hardest, Judge).
3. **A call goes through ReqLLM** with the provider's wire (`:anthropic`, `:openai_chat`,
   `:openai_responses`, `:google`), and a step that uses tools goes through Ash AI's tool loop, so
   a tool is the same Ash action the MCP hub runs, under the same policies. The model catalog is
   `llm_db`'s. #255 calls no model; #256 adds the call.

## What it costs

- A provider whose API speaks none of the four wires needs its own ReqLLM provider before a plugin
  can name it.
- The boundary test reads atoms, so a module named only in a string (`Module.concat/1`) passes it;
  code review catches that.
