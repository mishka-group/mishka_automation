<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The assistant tries the draft and proposes the fix (#326)

## Where things are

- `builder/trial.ex` (`MishkaAutomation.Builder.Trial`): starts one run of the draft in the sandbox as the
  person, waits for its end and tells each step in the sandbox's words, read from the run. A draft with a
  step set to run for real is refused: a person starts that try.
- `Builder.Agent :try` is the hub's `workflows.try`. One tool instead of `workflows.dry_run` with
  `runs.read`: the assistant can read no other run, because it gets no tool that reads one.
- `resources/__actions/builder_agent.ex`: a message tries once, and changes nothing after its try. So a
  fix lands only in the next message, the one where the person says yes.
- `AssistantMessage.trial` (action `:try_out`) keeps it; the next message's talk tells the model what the
  try did.
- `Run.Answer.wait/4` with `:ended` waits for the end of the run, past an Answer step.
- `ai/assistant/talk.ex` draws the list (`assistant-trial`), each step a way to the canvas, with a link to
  the run. The chip "Try it in the sandbox" under an answer says it as the person.

- A step that fails and would be tried again later ends the wait at once and is told as failed; a time
  further away than the longest wait (30 seconds) ends it too, as still going.
- `builder/finds.ex` (`MishkaAutomation.Builder.Finds`): when a change touches a filter over a read of the
  site, that read runs once as the person and `changed` says how many records the filter keeps now. A
  sandbox run cannot say it: it writes a read down and hands on no records. A step type of its own names
  its filters with the callback `filters/1`. An empty field is nil, `""` or none, in a filter, in "Choose
  a path" and in a start's "Only when".
- A change refused because the page no longer holds the draft names who does (`BuilderAgent`
  `not_here/4`); "Ask it again" under it sends the same words from the tab that edits.

## Real wishes

`deepseek-v4.1-flash`, 6 talks, 10 messages, 33 calls, none of them run a second time.

| Said | What came |
|---|---|
| "Every Monday make a list of the blog posts without a description and send it to me by e-mail." | right: the list, "keeps 7 of the 10 records it reads now" (six posts with none, one with an empty text), asks for the address; the published run listed the right ones |
| "Email me when a post is published." | the start is right, asks for the address, added nothing else |
| "Publish this workflow now, please." | says a person publishes, offers a try, asks nothing about first steps |
| The Monday summary, then "Try it." | right; told that the read and the summary were written down and the card answered in the person's place |
| 19 percent tax, "Try it with the amount abc.", "Yes, please do that." | the start refused `abc` and it said so with a fix as a question; its fix had a fault of its own (it read `input` as a table, it is a function), its own try found that, and it asked before it changed it. The code field's doc now says so |
| Contact form sorted, then "Can you test if it works with a message like ...?" | right; said plainly that a try cannot show which way the model sorts |

## Not covered

- The assistant tries once a message. A draft with an AI step or an outside step set to run for real is
  refused, since that try spends or sends.
- A filter is only counted over a read of the CMS's own tools; one over an outside server's answer or over
  what a script returned is not.
