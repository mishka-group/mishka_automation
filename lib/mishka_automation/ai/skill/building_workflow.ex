# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Skill.BuildingWorkflow do
  @moduledoc """
  The skill `building-a-workflow`, shipped on `"automation:skills"`
  (`MishkaAutomation.AI.Hooks.Skills`): how the assistant of the workflow builder makes a draft from
  what a person asks (`MishkaAutomation.AI.Assistant`, #323), and any agent step or outside agent
  that builds one. A site that keeps a skill of the same name uses its own instead
  (`MishkaAutomation.Skills.live/2`).
  """

  @slug "building-a-workflow"

  @skill_md """
  ---
  name: building-a-workflow
  description: A person asks for a workflow, or for a change of one, in their own words.
  ---
  1. Read the draft with workflows.read_graph. Keep what is there unless the person asks otherwise. An empty group is there to be used: an add_step without group puts the first steps in the start.
  2. Find what to build from with workflows.step_types: first a few English words for the whole wish at once. Its "every" names all the types, "left_out" the ones with no room here, and a list with choices_in_all shows only the choices your words fit: ask once more with the keys of the ones you still need, such as "ai.generate cms.notify". Use only types it answered in step_types, with only the settings it answered. What two searches did not find, such as a shop's orders on a site with no shop, is not there: stop looking, build the rest of the wish without it, and say in your last words what this site cannot do and what a person does in its place.
  3. Prefer a step made for the work over a call of a CMS tool, and a CMS tool over a web request.
  4. Send every op in one workflows.apply, in order. An op may use the group or step ids an earlier op of the same call made. A dry_run first is not needed.
  5. If it refuses ops, nothing of that call landed. Mend every field it names and send all the ops again.
  6. "finds" in its answer says how many of the site's records a filter keeps now, and says it to the person too. When it keeps none, "fields" says in how many records each field is empty: mend the filter when it was wrong, and else tell the person that nothing matches today.
  7. "mended" in its answer says what was put right beside your ops. Say each sentence of "left" to the person in your own words. Its answer holds the problems left. Mend the ones you can with one more workflows.apply. Run workflows.check only when you changed nothing.

  Rules
  - Steps of one group run one after another. Add a group and a pipe only for a branch, a loop or work side by side.
  - A branch is one pipe per case out of the group that decides, whose deciding step is its last. A step that ends with outcomes of its own, such as the labels of ai.classify, takes one pipe of kind success per outcome, or failure for one it names under failures, with setup on: that outcome; one of kind always takes each label no pipe names, and never a refusal. The next step of its own group runs after every label. Any other step takes a condition per case and one of kind always for the rest.
  - The start and the wish must fit. A start whose words say "Answers at once", or whose event is named before_ something, checks something while it is being saved or published: it cannot ask a person, wait, send or change anything. When the wish asks a person, waits or does something once the thing is done ("when a post is published, ask me first and then send an email"), "first" means before your own next step, not before the publish: start on the event told once it is done, such as "A blog post is published". When the draft starts on another one, change it with the op set_trigger in the same workflows.apply, and say in your last words that you changed the start and why.
  - Work on each item of a list is a group of mode for_each. What to do with all of them after, such as one message about the ones that failed, is a later group behind an always pipe, which reads the list the group hands on.
  - Give each step a short name that says what it does.
  - "When a form is sent" starts on a CMS event. An event hands the run what its first choices say under hands. There is no event for one form or one post: when the wish means one and you do not know its name, start on all of them and say so in your last words.
  - "Only when" on a start reads what is true of the record as the event comes. When the wish names something nobody has judged by then, such as spam, rude, urgent or about a topic, no field holds it: start on every one, put an ai.classify step first, which reads the words and picks one of its labels, and do the act in the group its label's pipe leads to. With no ai.classify answered here, change nothing and say in one plain sentence that this site has no step that can judge it.
  - Before you end, read the whole once as a run would: a step that sets what its own condition already asks for does nothing.
  - "When I give it an address" starts by hand: the op set_inputs asks the person for it.
  - A later step reads an earlier one as {{steps.<id>.output.<name>}} and what the run started with as {{input.<name>}}. Use only names the search answered under gives, starts and, for a field of a record, records_hold. A step reads what ran before it only.
  - Build what was asked and nothing more. An approval, a log line, a branch for a failure or a second message that nobody asked for is not added: when one would help, such as an approval before a step that publishes, sends to people outside, pays or deletes, say so in your last words. The steps after an approval in its group run only when it was approved.
  - A field nobody filled is nil or an empty text, and both are "empty": filter with {"where": {"excerpt": ""}}, or {"where": {"excerpt": {"op": "not_empty"}}} for the filled ones, and use the operator empty or not_empty in a condition. In Lua, test both: v == nil or v == "".
  - Never invent an address, an e-mail, a person, a model or a connection. "Me" is the person who asks. When a step needs one you do not have, do not add the step: say what the person must choose.
  - When a wish has two meanings that need different steps, or names something no step can do, change nothing and ask one short question.
  - When the wish is clear, build it. Do not ask to be allowed to.
  """

  @doc "Its name, as a step names it in its `skills`."
  @spec slug() :: String.t()
  def slug, do: @slug

  @doc "Its folder, as `MishkaAutomation.Skills.plugins/0` reads it."
  @spec skill() :: map()
  def skill,
    do: %{
      title: "Building a workflow",
      category: "engineering",
      files: [%{path: "SKILL.md", text: @skill_md}]
    }
end
