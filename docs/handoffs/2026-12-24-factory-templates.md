<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The factory templates (#40)

All five factory workflows can be used, and the page Coding agents shows them. "New task" there starts
"Issue to pull request".

## Where things are

- `lib/mishka_automation/coding/template/`: the five templates, added by `hooks/coding_templates.ex`.
- `coding/hosts/github/open_work.ex` and `coding/alike.ex`: the step "Look for open work".
- `coding/hosts/github/issue.ex`: the step "Read an issue", whose `outside` says that a stranger wrote some of it.
- `coding/hosts/github/pull_news.ex` and `pulls.ex`: what a webhook tells of an open pull request.
- `coding/tasks/vouch.ex`: a person's yes for one task from outside and one machine.
- `coding/step/choices.ex`: what a start may choose for a Coding agent step.
- `coding/tasks/task_form.ex`: "New task", a run of a workflow or a task alone.
- `coding/hosts/github/signed.ex`: what every step that asks GitHub shares.
- `coding/factory.ex` and `web/coding/factory_card.ex`: the five cards.

## Good to know

- "New task" finds its workflows by `template_key`. A copy of one, or one built by hand, has no key and is not offered.
- The review may refuse or give no fitting answer: the change then goes to the person as it is.
- `test/mishka_automation/coding/scenarios/issue_to_pr_test.exs` has the whole road on stand-ins.
- GitHub's answers in the tests are written from its docs. No real repository was asked.

## Next

- The road once with a real agent and a real repository. No page of it was seen in a browser yet.
