# Handoff: each answer says its model, its time and its cost

2027-01-01, #434. `MishkaAutomationWeb.AnsweredBy` draws the line, `MishkaAutomation.Spend.AnsweredBy` holds its facts.

- **Done**: an answer of the assistant keeps `answered_by` and `ended_at` as it ends (`Actions.EndAnswer`), a bot's item
  `answered_by` (`Bots.Wakes`). The line reads nothing but the site's zone, which is in the settings' cache.
- **Decided**: it is a `details` of one line, so a press, a tap and the Enter key open the rest. Two models: the last one
  is named, with "+1".
- **Decided**: how long it worked is the time of its turns. The time a card waited for a person is not in it.
- **Decided**: a first call the provider failed leaves no model behind, so that answer has its time alone. Its note says
  what the provider said.
- **Old answers**: `custom_statements :fill_answered_by` of `AssistantMessage` (`Spend.AnsweredBefore`) fills them once,
  from their run and its turns. Where those are gone the line has the time only.
- **Other places**: the Turns tab, a skill's test on a draft, a "What changed" note, a lesson a model wrote or worked into
  a prompt, and a bot's mailbox draw the same line. The Cost tab and a bot's wakes are tables, so they got the time and the
  model in their own cells, and a captured note says both in its sentence.
- **Not done, on purpose**: "Try it" of a template and "Run it once" of a step type show what each step did, not an
  answer. The run's page they link to has the line.
- **Migration**: `answered_by` and `ended_at` on the assistant's messages, `answered_by` on the bots' items.
- **Files for agents**: `CHANGELOG.md` updated. `GLOSSARY.md`, `TODO.md`, `FRICTION.md` and `usage-rules.md` not needed.
- **Checks**: `mishka_automation_web/answered_by_test.exs`, `builder/assistant_tab_test.exs`.
- **Next**: "picked by hand" joins the details with #403.
- **Questions for the owner**: none.
