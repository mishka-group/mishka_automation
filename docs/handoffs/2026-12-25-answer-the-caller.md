<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A workflow answers a CMS event (#146, #147)

A memory workflow whose start is an event that waits for an answer runs inside the action that asks, and lets it pass,
refuses it with a sentence on the form, or says a value (ADR 0080).

## Where things are

- `triggers/answer.ex`: the action's side, the helper, the fallback, telemetry `[:mishka_cms, :automation_tap, :answered]`.
- `triggers/answer/shape.ex`: the event's data as a run's input, and the answer back into the data.
- `triggers/answering.ex`: what such a workflow may hold. Read by the builder's Audit, `Changes.Publish` and
  `Changes.MayAnswer` (a trigger added or switched on, a workflow resumed).
- `triggers/events.ex`: which events are answered (`answer`); `hooks/resource_events.ex` `asks/1` reads the core's.
- `triggers/taps.ex`: the listened set says which trigger answers; `answering/2`.
- `workflow/trigger.ex` `Event`: `delivery`, `timeout_ms`, `fallback`, `refusal`; `delivery` is written from the event.
- `test/scenarios/answer_the_caller_test.exs`, with `test/support/answer_desk.ex` and the stand-in blog.

## A start that cannot wait

A person who wants "when a post is published, ask me first" picks "Before a blog post is published". So:

- The picker (`Events.options/2`, one for the form, the trigger form and the builder) puts an answering event after every
  other of its group and says that it cannot ask a person.
- `Events.told_after/1` names the event that tells the same once it is done: `after` and `once` of a described event, else
  the resource's own `after_<action>` (`ResourceEvents.told_after/2`). It is never made from the name.
- The Audit's `answer_start` is one row, first, for a line with a step that waits, or one that changes something while
  nothing answers. Its button starts on that event, and moves what reads the event's fields (`input.title` to
  `input.post.title`) while the workflow has one start. A Lua script's `input().title` is not moved.
  A start with nothing that answers yet offers both: this button and "Run it in memory".

## Good to know

- `memory.answer_ms` (800), `answer_max_ms` (2,000, a row of the site's Limits) and `answer_at_once` (8, config only).
- The taps' table belongs to the application, so a tap keeps answering while the taps' process comes back.
- `blog:post:before_publish` is fired by Mishka Blog for every way a post goes live; until that release is on a site the
  picker offers the core's own `before_*` events only.
- A page of a site is asked about at `cms_core:page:before_create`. The core this repository has now fires it for a site
  admin's page and not for a master's; its next release asks for both. The form reads which one it is from the action itself
  (`ResourceEvents.master_unasked?/2`) and says so, so the sentence goes by itself with that release. A blog post is the same:
  `blog:blog_post:before_create` is a site admin's only.
- The Settings tab's run mode and run limit live on the workflow alone (`Changes.SaveDraft`, the table there). A builder that
  is open follows both (`Builder.Document` `overlay/3`); a new setting that the builder also shows goes the same way.
- On several servers one may learn of a tap before it made the tap's module. mishka_installer 0.1.19 then runs no plugin of
  the event there, and an event that refuses on failure refuses. The next release leaves the tap out of the chain on that
  server until it has the module.
- A server that starts removes the other servers' taps from the shared table. Every server hears that and the ones whose
  sites listen register the tap again at once, with nobody saving a workflow (`Taps.heal/4`, tested in the scenario).
