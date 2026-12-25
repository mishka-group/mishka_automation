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
- `test/support/assistant_wishes.ex`: 28 wishes, each with what a good draft holds and what a run of it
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

## Fresh wishes through the tab, 2026-12-23 (#324)

Fifteen talks, 40 messages, typed into the Assistant tab with 12 calls a message; nobody tuned anything
for them, and each keeps its first answer. Cost is the model's list price (the plan it ran on says 0).

| Talk | Messages | Result | Calls | Tokens | Cost | Seconds |
|---|---|---|---|---|---|---|
| `price_list` (a list input) | 1 | right | 5 | 53,282/3,300 | $0.013 | 32 |
| `topic_language` | 2 | 1 right, **1 not helped**: no op could give a choice its options | 17 | 228,693/15,400 | $0.058 | 179 |
| `slow_pages` | 1 | right | 4 | 46,978/6,242 | $0.014 | 85 |
| `two_languages` | 1 | right | 9 | 192,383/6,608 | $0.044 | 72 |
| `blog_is_dead` | 3 | asked, then 2 right | 11 | 112,731/7,975 | $0.029 | 75 |
| `backup` (Dropbox) | 1 | says there is no such step, asks | 4 | 43,734/2,306 | $0.011 | 39 |
| `pdf_summary` | 1 | **in part**: starts on every upload, and says so | 4 | 36,755/2,055 | $0.009 | 22 |
| `watch_changes` (template) | 2 | 1 right, asked for an address | 7 | 55,272/7,653 | $0.017 | 64 |
| `digest_changes` (template) | 5 | 4 right, asked who the second person is | 15 | 101,723/10,316 | $0.029 | 110 |
| `review_template` (template), an Undo | 5 | right | 23 | 237,584/12,875 | $0.058 | 163 |
| `morning_comments`, an Undo | 6 | 5 right, asked for an address | 23 | 258,444/23,126 | $0.070 | 225 |
| `support_talk`, an Undo | 7 | right | 23 | 175,211/10,275 | $0.043 | 129 |
| `publishing_day` (13 steps) | 1 | **in part**: no e-mail steps, and says so; a slug that works once, unsaid | 6 | 114,334/14,890 | $0.035 | 110 |
| `survey_choice` | 3 | right | 9 | 75,586/3,075 | $0.018 | 47 |
| `image_alt` | 1 | **misled**: `type is "image"` never holds, it is "images" | 3 | 22,836/2,385 | $0.007 | 30 |
| **All** | **40** | **31 right, 5 asked, 2 in part, 1 not helped, 1 misled** | 163 | 1,755,546/128,481 | $0.45 | 23 min |

Each fault was ours and has its row in `FRICTION.md`: the choices of an input, the values a field of an
event has, a start that never fires, a role nobody has, a slug that is the same every run. The address
of a person the site knows is asked for each time: #353.

Then, with those causes mended, three talks nobody had asked before, each about one of them:

| Talk | Messages | Result | Calls | Tokens | Cost | Seconds |
|---|---|---|---|---|---|---|
| `video_file` ("only a video", "tell an editor") | 1 | right: `videos`, `role:editor` | 7 | 76,992/2,820 | $0.018 | 26 |
| `month_review` (a post every month) | 1 | right: the month is in its slug | 7 | 175,211/14,891 | $0.047 | 127 |
| `tone_reply` (two choices), an Undo | 4 | right | 13 | 90,071/4,665 | $0.022 | 52 |

## What the real answers changed

Each has a test with a stand-in model or with none, and its row in `FRICTION.md`: all wrong ops told at
once, a loop's results named, a place for a step, a list input, "tell me" finds "Notify people"; the
Audit warns of a step that reads what has not run and of a field no record has; "Change the data"
refuses a rule that would make nothing. The last three help a person at the canvas as well.

## Open

- "Send it to me by e-mail" needs an address typed: #353.
- Calls a message: the rounds above had 8, and three right drafts ran out before their last words, so a
  site has 12 unless it sets another number (never more than 20). Of the 40 messages of the tab one used
  all 12; the dearest cost $0.045 on this model.

## Gotchas

- A recording replays answer k for call k, whatever is asked. Change the tools and the old answers meet
  new refusals: `misses` in `assistant_wishes.ex` says what each lacks today, this table what was then.
- Record with `mix mishka_automation.ai.record <file> --only wish:<key>`, one at a time; it writes the
  first answer over. Never record an unseen wish again after a fix: write a fresh one.
