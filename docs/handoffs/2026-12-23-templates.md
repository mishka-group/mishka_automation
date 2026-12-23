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
  (`described`), `ai.extract` (`choices`), `cms.tool_call` (`about`, `by`, `older_than_days`, `order`,
  `since_done`: `StepType.Since`, read from the runs, no column of its own), and
  `StepType` `writes` tells a change of a record from a new one, so a start on new records is no
  loop (`Workflow.Definition`).
- Tests: `test/scenarios/content_templates_test.exs`, `outside_templates_test.exs`,
  `ai/ready_templates_test.exs`, `ai/ready_recorded_test.exs`; they share `test/support/ready.ex`,
  `blog_desk.ex` and `document_desk.ex`.

- A template is tried before its connection is there: `no_connection` holds a publish and is no
  error, and `Engine.Sandbox` writes a "sample answer" line. A name the steps read into
  (`input.pull_request.title`) is typed as JSON (`Schema.read_groups/2`), filled with the template's
  `sample_input`.
- What a person typed in a template's questions is kept on the node for an hour, per person and
  template, until the workflow is made or the window is closed with Discard (`template/__page/kept.ex`), so a
  reload opens the window with it.
||||||| parent of fb059f77a (docs: what holds a publish, and how a try ends)
- A default that only shows the form of an answer calls itself an example (`example/repository`,
  `example-channel`, anything on `example.com`): `Template.default_answers/1` leaves it out, so the
  box opens empty and empty is refused.
- A try is dropped with the page that made it (`Template.Page.Try.watch/2`), so a link to its run opens
  a new tab. A suite that tries on a page has `setup :end_tries`.
- A step whose tool no run may use holds a publish like a missing connection: `Tools.Stopped`, read by
  the Audit and by `Changes.Publish`.

## Open

- Nine of the design's templates, each with what it waits for: `TODO.md`, "Templates".
- The three "Second brain" ones are the knowledge lane's.
- A look at each in Chrome against a real help desk and a real GitHub repository.

## Host

Nothing to migrate for these.
