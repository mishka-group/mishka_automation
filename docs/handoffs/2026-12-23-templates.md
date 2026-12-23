<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Nine more templates (#20, #34)

## Where things are

- `template/share_post.ex` (no AI) and eight under `ai/template/`: `docs/ai.md`, "The other
  templates that ask a model". Shared: `template/asks.ex` (question fragments), `template/questions.ex`,
  `ai/template/parts.ex`, `ai/template/github.ex`.
- What the steps learned for them: `data.transform` (`links`, `as`, `first_line`), `health_check`
  (`described`), `ai.extract` (`choices`), `cms.tool_call` (`about`, `by`, `older_than_days`, `order`), and
  `StepType` `writes` tells a change of a record from a new one, so a start on new records is no
  loop (`Workflow.Definition`).
- Tests: `test/scenarios/content_templates_test.exs`, `outside_templates_test.exs`,
  `ai/ready_templates_test.exs`, `ai/ready_recorded_test.exs`; they share `test/support/ready.ex`,
  `blog_desk.ex` and `document_desk.ex`.

## Open

- Nine of the design's templates, each with what it waits for: `TODO.md`, "Templates".
- The three "Second brain" ones are the knowledge lane's.
- A look at each in Chrome against a real help desk and a real GitHub repository.

## Host

Nothing to migrate for these.
