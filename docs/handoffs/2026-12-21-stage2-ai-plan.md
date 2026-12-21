# Handoff: Stage 2 plan, AI steps, model providers and budgets (2026-12-21)

Plan only: no production code changed. The plan is the comment "Build plan (2026-12-21)" on #18
and its fifteen sub-issues. The agent-loop spike is answered on #7 (closed).

## Where things are

- **Decided:** `ai.agent` runs on Ash AI's `AshAi.ToolLoop`; a tool review is a decision card
  (ADR 0007); the turns are rows. Jido 3's ReAct stays possible as a second step type from a plugin.
  The reasons and the measured table are on #7. The ADR is written by the first build stage (#255).
- **The package:** a folder of this repository (`lib/mishka_automation/ai/`) behind installer
  events, checked by a boundary test; it moves out as `mishka_automation_ai` when Automation can be
  on Hex. The owner may still ask for the separate repository now.
- **Order:** #218 (Jido pin to `main` HEAD), #255 and #257, #256, #259 and #263, #258, then #260,
  #261, #262 and #264 beside each other, #265, #266, #267 and #268, and #269 last. Each issue
  names its files, events, board, tests and "Done when".

## Facts the spike found (also in `docs/agents/jido.md`)

- `AshAi.ToolLoop.run/2` answers only `{:error, :max_iterations_reached}` at the cap: read
  `stream/2` to keep the turns and the usage.
- ReqLLM's `openai` provider sends a model it knows to the Responses API. An OpenAI-compatible
  address needs the chat-completions wire: a model given as a map, or a plain compatible provider.
- Extra headers go in `req_http_options: [headers: …]`, for JSON and for streaming calls.
- ReqLLM streams through Finch, so `Req.Test` does not see a stream: the test kit's stand-in is a
  small local server.
- Jido 3's tool review resumed after an OS restart and after the tool's and the agent's code
  changed; its window is fixed at 5 minutes, and on a node that had not loaded Jido's modules the
  first activation answered `:invalid_persistence_record`.

## Open for the owner

- The eval bench of #18's "Evals" section is planned with #43, not in Stage 2 (the rows exist).
- A separate repository for `mishka_automation_ai` now, or the folder first (the plan's choice).
- Real keys for Anthropic's own API and Gemini, to record their conformance answers; until then
  only an OpenAI-compatible gateway is recorded.

## Next

Start with #218, then #255 and #257 beside each other.
