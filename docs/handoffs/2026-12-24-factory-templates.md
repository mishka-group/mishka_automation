<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The factory templates (#40)

"De-duplicate first" and "Post-deploy check" can be used, "CVE watch" is pale with its reason, and the page
Coding agents shows the five factory workflows.

## Where things are

- `lib/mishka_automation/coding/template/`: the three templates, added by `hooks/coding_templates.ex`.
- `coding/hosts/github/open_work.ex` and `coding/alike.ex`: the step "Look for open work".
- `coding/hosts/github/signed.ex`: what every step that asks GitHub shares.
- `coding/factory.ex` and `web/coding/factory_card.ex`: the five cards.

## Good to know

- `waits/0` of a template is the sentence of a card nobody can use yet. Take it away and the card can be used.
- The scenario runs CVE watch with a log line in place of its coding step.
- GitHub's answers in the tests are written from its docs. No real repository was asked.

## Next

- With a coding step that works on a repository: give CVE watch its repository and remove its `waits/0`.
- "Issue to pull request", then "Pull request babysitter": their cards come from `coding/factory.ex` by key.
