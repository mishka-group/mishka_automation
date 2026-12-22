# Handoff: the URL template and `ask/1` (#269, first part, 2026-12-22)

The template "A URL to a draft blog post, with approval" and `MishkaAutomation.ask/1`, one question
to a model from an extension. `docs/ai.md` says how both work.

## Where things are

- **The template:** `ai/template/url_to_draft.ex`, its skill `ai/skill/blog_post.ex`, both offered by
  `ai/hooks/{templates,skills}.ex`. Its budgets: `c:MishkaAutomation.Template.budgets/1` and
  `resources/__changes/template_budgets.ex`. An extension it needs: `Template.installed?/1`.
- **A text from outside in a prompt:** `ai/fence.ex`; the words of a page: the rule `words` in
  `step_type/transform.ex`.
- **`ask/1`:** `ask.ex` is what the core knows (the event `"automation:ask"`), `ai/ask.ex` answers.
  Its hidden draft: `resources/__fragments/workflow_ask.ex` and `__changes/ask_draft.ex`.
- **Tests:** `test/scenarios/url_to_draft_test.exs`, `ai/ask_test.exs`,
  `ai/security_review_test.exs` (stand-in only, never a real provider),
  `ai/template_recorded_test.exs`. They share `test/support/url_to_draft.ex`, `blog_desk.ex` (a
  stand-in of the blog) and `go_gateway.ex`.

## Numbers

A question: ten named queries before its run starts, two for `available?/2`, none for a request that
is not right. The template's real run: two calls, about $0.001 at list price.

## What to know

- The writing step uses the job `default`, not `writing`: `writing` never moves to its cheaper model
  at a budget's warning line, and the issue asks that it does.
- The writing step is an `ai.extract` that gives `title` and `text`, so "Ask for changes" may change
  either. Its `heading` setting takes a repeated title off the text (`Extract.once/2`), and a text that
  holds only the title is asked again. A real model (`deepseek-v4.1-flash`) changes the title, the text
  or both on a note and keeps the rest (`ai/template_recorded_test.exs`).
- A note goes before "use only the facts" in the writing step's instructions, and a round that gives back
  the last draft is asked once more, then said on the card (`Extract`, `sent_back/3` and `changed/2`).
- A refused answer of any template's questions is worded by `Template.Questions.refused/2`.
- `ask/1` asks no Automation permission of the person: the extension checks its own button.
- `StartRun` reads the workflow as its caller asked (`authorize?: false` stays so), which `ask/1`
  needs for a person with no Automation permission.

- The template starts by hand. A webhook start added to it works with `{"url": "..."}` as its body
  (`test/scenarios/url_to_draft_webhook_test.exs`); `docs/ai.md` says as whom it runs.
- A step reads `run.number` (`Engine.Data.run/1`); a step's request is pinned, capped and follows
  three redirects (`StepType.Net`).

- What holds a publish is the to-do list, never the Audit: `ai_no_key` was a warning there and held
  nothing. A to-do item of the level `"warning"` is a warning of the Audit that holds
  (`Publishing.holds?/1`).
- A step answers `{:error, %{message:, retryable: false}}` for a failure no retry helps; `Net.request/1`
  says so with `{:refused, sentence}`.

## Left

- The illustrated guide and the stage's close (#269 stays open). The template was checked in Chrome
  with the real blog and a real model; what that found is fixed.
