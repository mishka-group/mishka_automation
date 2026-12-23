<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# One message changes a workflow's draft (#323)

## Where things are

- `ai/assistant.ex` `ask/3`: one run with one Agent step on the job `assistant`, as the person and in
  the workflow's project (ADR 0053, `docs/ai.md` "The assistant of the workflow builder").
  `resources/assistant_message.ex` is the talk; `resources/__actions/end_answer.ex` says how an answer
  ended (`done`, `asks`, `stopped`, `failed`), what changed, what was tried and what to say next, all
  computed, never the model's word.
- `builder/step_search.ex` (`workflows.step_types`), `builder/agent_op.ex` (`workflows.apply`): what the
  assistant and every outside agent build with. The words a model reads are there and in the plugins
  (`reads/1`, `lists/1`, `asked_by/0`, `hands_on/0`), never in the prompt.
- `test/support/assistant_wishes.ex`: 26 wishes, each with what a good draft holds and what a run of it
  does. `ai/assistant_recorded_test.exs` replays each answer, publishes its draft and runs it. They are
  the first examples of the assistant's suite when #329 is there.
- Needs mishka_cms_builder 0.0.6-alpha.1 (on Hex, required in `mix.exs`, still optional): a site without
  the builder has no assistant, and `ask/3` answers `:not_available`. A host makes one new table,
  `mishka_automation_assistant_messages`.

## The hand check: real calls, 2026-12-23

`deepseek-v4.1-flash` on OpenCode Go, 8 calls a message at most. Tokens are in/out, thinking included.

The six wishes the tools were tuned on, once more on the last code:

| Wish | Result | Calls | Tokens | Cost |
|---|---|---|---|---|
| `weekly_posts` | right | 3 | 20,008/1,594 | $0.0025 |
| `contact_form` | right | 7 | 67,714/4,752 | $0.0052 |
| `morning_check` | right | 4 | 35,414/3,669 | $0.0040 |
| `page_to_post` | right | 5 | 68,324/3,170 | $0.0055 |
| `new_file` | right | 3 | 21,153/1,002 | $0.0018 |
| `no_such_step` | says no step prints, changes nothing | 2 | 12,930/1,639 | $0.0024 |

Twenty nobody tuned for, five a round. Each keeps its first answer. "Right" holds all it asks and its
draft did it when run; "misled" is a wrong draft shown as good or a question shown as done; "not helped"
said plainly what is missing.

| Round | Right | Draft right, calls ran out | Not helped | Misled | Calls | Tokens | Cost |
|---|---|---|---|---|---|---|---|
| 1 | 1 (`old_posts`) | 1 (`arabic_form`) | 2 (`published_links`, `nightly_pages`) | 1 (`make_it_better`) | 27 | 391,283/35,878 | $0.0395 |
| 2 | 2 (`old_content`, `social_card`) | 1 (`spam_comment`) | 0 | 2 (`evening_teasers`, `three_addresses`) | 26 | 276,857/18,472 | $0.0219 |
| 3 | 2 (`big_file`, `form_reply`) | 0 | 1 (`spanish_posts`) | 2 (`news_lines`, `the_comments`) | 25 | 305,694/17,440 | $0.0224 |
| 4 | 3 (`comment_list`, `three_ideas`, `newsletter`) | 1 (`no_excerpt`) | 1 (`address_list`) | 0 | 32 | 482,605/23,718 | $0.0283 |

Claude Haiku 5.5 on the five of round 4, the same code: 2 right (`three_ideas`, `newsletter`), 3 not
helped or not as wished and said so, none misled; 23 calls, $0.367, thirteen times the cost. The limit
was our tools (both failed `address_list`, since no op could make a list input), not the small model.

## What the real answers changed

Each has a test with a stand-in model or with none, and its row in `FRICTION.md`: all wrong ops told at
once, a loop's results named, a place for a step, a list input, "tell me" finds "Notify people"; the
Audit warns of a step that reads what has not run and of a field no record has; "Change the data"
refuses a rule that would make nothing. The last three help a person at the canvas as well.

## Open

- The card and the tab of the builder: #324, and the look in Chrome with it.
- 8 calls a message: fourteen right answers took 2 to 8 calls, half of them 4 or fewer, and three right
  drafts ran out before their last words. 12 is the proposal: the dearest message of 8 calls cost
  $0.016 on this model, so one of 12 stays near $0.03, far under the owner's cap for a message ($0.30).
- The inputs form has no place for the fields of a list (#346).

## Gotchas

- A recording replays answer k for call k, whatever is asked. Change the tools and the old answers meet
  new refusals: `misses` in `assistant_wishes.ex` says what each lacks today, this table what was then.
- Record with `mix mishka_automation.ai.record <file> --only wish:<key>`, one at a time; it writes the
  first answer over. Never record an unseen wish again after a fix: write a fresh one.
