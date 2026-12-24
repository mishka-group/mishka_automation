<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A workflow starts from a person's own words (#325)

## Where things are

- `drafter.ex` (`MishkaAutomation.Drafter`, event `"automation:drafter"`): who drafts on a site, or why
  nobody does. The AI part names `AI.Assistant` (`ai/hooks/drafter.ex`); without it, or with Automation
  off, "Describe it" is not offered at all, and the form is what it was.
- `resources/__changes/keep_wish.ex`: `Workflow :create` and `:master_create` take `start_with:
  "describe"` with `wish`. The sentence is the talk's first message, in the same transaction as the
  workflow, and it waits there. An agent of the hub cannot start one so: only a person can.
- `ai/assistant.ex` `ask_kept/2`: the builder's Assistant tab sends that message once, from the page of
  who wrote it, because only a page the person has open may let a run change the draft. A page loaded
  again, a second person's page and a viewer's send nothing.
- `builder/live.ex` `overlay.wish?`: the page opens on the Assistant tab by one hidden element with
  `phx-mounted`, no JavaScript of its own.
- The form is `resources/__fragments/workflow_admin.ex`; what it says when nobody can draft is
  `WorkflowParts.nobody_drafts/1`.

## Ways in

New workflow, "Describe it"; the head of Templates; the empty list of Templates
(`?new=describe`).

## Real calls

`deepseek-v4.1-flash`, 12 calls a message, through the page as a site admin, first answers as they came.

| Said when it was made | Result |
|---|---|
| "Every Monday at 9, write a short summary of last week's posts and send it to me for approval." | right in 3 calls, 18 s: the schedule, the posts, the summary, the approval. Published and run: it asked, and went on once it was approved |
| "Tell the right people when something happens." | asked which people and which event, 2 calls, 5 s. "The editors, in the bell, when a new comment waits for approval." made it, 4 calls, 20 s, and a run of it told them |
| "When a customer writes that a parcel is late, look up the order, answer with the tracking link, and ask me before any refund." | first try: not helped. The test site has no shop, it searched for one until the 12 calls were used, and changed nothing. The skill now says to stop after two searches and build the rest. Second try: right as far as the site goes, 8 calls, 55 s: any form sent, a model that tells whether it is a late parcel, a bell for the person, and a plain sentence that this site has no orders, tracking or refunds |

## To know

- A page closed or loaded again while the assistant works ends its right to change the draft. The answer
  then says so ("The page this was asked on was closed or loaded again…") to the model and to the person;
  it said the person may not do this (`resources/__actions/builder_agent.ex` `not_here/1`).

- `Drafter.ready(nil)` is `:ok` for a master who has not picked the site yet: the site is asked once it
  is picked, and again when the form is sent.
- The Trigger part of the form stays for "Describe it", with a line that says the assistant sets it.

## The second round of "Describe it" (#325)

- `Triggers.Events`: an action and the one a master runs in its place (`publish`, `master_publish`) are one
  choice, and a trigger on either name taps both (`Hooks.ResourceEvents.twins/1`). A workflow that had one
  start on each of the two now starts twice for one press: take one of them out.
- `Hooks.PostEvents` describes `blog:post:published`, which also hears a scheduled post and one saved as
  published. An event's id never comes from its `actor` any more: a person's second post was dropped as the
  same event.
- The skill: what nobody has judged yet needs `ai.classify`. The Audit's note `waits_each_time` names the
  steps each run waits at, and an answer shows it.
- An answer whose page was loaded again ends as `stopped` with "Ask it again".

| Said (`deepseek-v4.1-flash`, once each) | What came |
|---|---|
| "Make a social summary when a post is published." | right: starts on "A blog post is published (any way)", one model step, says that nothing sends it |
| "Hide spam comments." | right: starts on each comment, Classify, then marks the spam ones; says where each run waits |
| "Every Monday at 8 make a list of our draft posts and tell me in the bell." | right; says that no draft post is there today |
| "كل يوم في الساعة 9 صباحا أخبرني بعدد التعليقات التي تنتظر الموافقة." | first answer: Arabic, but its run failed, the comment tool was given an input it does not have. Asked again the same day: reads the comments, counts the pending ones, tells the person; its try passes |

## On a real blog, and what it showed

"Make a social summary when a post is published." was described, corrected in words, tried in the sandbox
and published on a lane's host. A post published by a site admin and one published by a master each started
one run, on the post's own site.

- `workflows.apply` answers `change_id` for `workflows.undo`; as `step_id` a model took it for the step it
  had just added.
- A step that reads `input.title` where the event hands `input.post.title` is told the right path
  (`Workflow.Definition`, rule `input_field`).
- `"automation:ai:agent:before_end"` lets a plugin have an agent step's model look at one more thing before
  the step ends. `AI.Hooks.AssistantMends` uses it: what the Audit of the draft still refuses goes back to
  the model, twice at most, in the same 12 calls, unless its answer is a question.
- A recorded wish that feeds an event its input by hand is checked against the fields the event says it
  hands (`AssistantRecordedTest`). "Published without an excerpt" had passed with a shape no event sends.
