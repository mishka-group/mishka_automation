<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The page of one skill and New skill (#65)

## Where things are

- `skills/page.ex` (`Skills.Page`): the page's reads. `read/2` finds a skill by its folder's name:
  the site's, a global one, a plugin's, else `:none`; for a master on All sites a name only sites
  hold answers the sites, and the page asks whose. `counts/2`, `lately/2`, `used_by/3`, `files/2`,
  `versions/3`, `compare/3`.
- `library/skill_form.ex` (New skill), `library/skill_version_form.ex` (the draft),
  `library/skill_files.ex` (their files as rows): gervaz tabs forms over `Skill :create` and
  `:new_version`.
- `live/admin/dashboard/library/skill.ex` answers the presses, `library/skill_parts.ex` draws.
- `Skill` actions `go_back`, `discard_draft`, `turn_off`, `turn_on`, `destroy` and their `master_`
  twins; `resources/__changes/skill_go_back.ex`, `skill_draft_discarded.ex`,
  `resources/__validations/skill_unused.ex`. The rules: `docs/ai.md`, "Skills (#262)".
- `Topics.skill_uses/1`, and `skills/1` tells of a removed one too. A global skill's changes go out
  on the topic of every site only, so a page of one site follows both and keeps what is its own.
- `Workflow :holding_skill` finds the workflows that name a skill in their live version or draft.

## Numbers

- The page: one query for the skill (two when it is off), two for the numbers and the workflows
  that name it, and what the tab needs: one for the latest uses, files or versions, three at most
  for Used by.

## Open

- **Test it on a draft** and **Who may use it** (#65), eval suites before a version goes live (#43).
- A look in Chrome as a site admin and as a master, on a phone too.
- On All sites the Library lists the global skills only; a site's is in the Library of that site.

## Host

New columns on the skills and their versions: `mix ash.codegen skill_page` and `mix ash.migrate`.
