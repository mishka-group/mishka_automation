# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Audit do
  @moduledoc """
  The workflow editor's Audit (`MishkaAutomationWeb.Builder.WorkflowKind`): every finding about
  the open draft at once, each with the kind of finding it is (`rule`), the heading it sits under
  (`group`), why it matters (`detail`), what to do (`suggestion`), the part it is about (`node`,
  `container` or `edge`) and the fixes that clear it (`fixes`), in the shape of
  `t:MishkaCmsCore.Builder.Kind.Document.problem/0`. The builder's Audit panel draws them; its
  Fix buttons call `fix/5` through the document (`MishkaAutomationWeb.Builder.Document`).

  ## Rules

  | Rule | Level | Group | Fix |
  |---|---|---|---|
  | `step_setting`: a setting a step needs is empty or wrong, a value a "Use a CMS tool" step hands its tool among them (`MishkaAutomation.Tools.Arguments`) | error | Steps | "Fill the default" when the setting has one |
  | `question_form`: Ask a question has no field | error | Steps | "Add an answer field" |
  | `step_check`: the step type refuses its settings | error | Steps | — |
  | `rule_path`: a Choose a path rule reads a path no run holds, one row per rule | error | Steps | — |
  | `line_read`: after lines meet, a step (or a pipe's condition, or a for-each list) reads a step its start's line never passes, one row per start | error | Steps | — |
  | `inner_read`: a step outside a for-each group (or a pipe's condition) reads a step inside it, which holds one answer per item (`MishkaAutomation.Workflow.Definition.warnings/1`); the sentence names `steps.<join>.output` | warning | Steps | — |
  | `no_path`: a step may end with an outcome no pipe follows (an agent's `capped`), and the steps after it then do not run, one row per step (`MishkaAutomation.StepType.unfollowed/4`) | warning | Steps | "It may end there": they go to the step's `ends_on` |
  | `never_allowed`: a rule under Never allowed, at any level, stops the step: its kind, or the tool a "Use a CMS tool" step calls (`MishkaAutomation.BlockRule.blocks_step?/2`); such a tool holds the publish. An agent's tools are `ai_never_allowed`'s | warning | Steps | — |
  | `tool_stopped`: a "Use a CMS tool" step's tool no run may use as the site stands (`MishkaAutomation.StepType.ToolCall.stands/3`): turned off in the Library, set to Never, a person's only, or nothing installed has it, so the run fails there every time: a publish is held and refused (`MishkaAutomation.Tools.Stopped`). One a rule under Never allowed stops is `never_allowed`'s | warning | Steps | — |
  | `tool_values`: a rule about what a "Use a CMS tool" step hands its tool asks a person first, or stops it (`MishkaAutomation.StepType.ToolCall.by_input/4`): named when the value is written in the step, "may" when the run gives it or the tool's own rule holds for the record the step changes. One that stops the written value holds the publish (`MishkaAutomation.Tools.Stopped`). One the tool meets whatever it is handed is `tool_stopped`'s | note when it asks, warning when it stops | Steps | — |
  | `inside_address`: a step calls `localhost` or an IP address inside this network, which every real run refuses, so neither a publish nor a try starts with it (`MishkaAutomation.StepType.Net.Inside`) | error | Steps | — |
  | `no_connection`: a step names a connection the site does not have, so it would fail in every real run: a publish is held and refused, a try is not (`MishkaAutomation.Connection.Missing`) | warning | Steps | "Connect it": a window with the connection form, its name and kind filled in (`MishkaAutomationWeb.Builder.ConnectWindow`) |
  | `called_stopped`: a "Run another workflow" step runs one that starts nothing (`MishkaAutomation.Workflow.Called`): archived, never published or gone, where a publish is held and refused, or paused, where what starts waits for it | warning | Steps | — |
  | `machine_off`: the machine a step names (`MishkaAutomation.Coding.Machines.Named`) takes no work of this project any more, where a publish is held unless an API model may do the step, or is off, paused, closed, busy or not ready now | warning | Steps | — |
  | `called_circle`: a "Run another workflow" step runs this workflow itself, or one whose live version leads back to it (`MishkaAutomation.Workflow.Circle`), so it starts itself until a condition or the site's limit ends it | warning | Steps | — |
  | `no_right`: a "Use a CMS tool" step calls a tool the workflow's owner may not use, or one of an outside server each person signs in to while the owner has not, whom every run nobody starts by hand acts as (`MishkaAutomation.Tools.Rights`); a run that will surely reach the step is refused at its start. The person who edits stands for the owner of a workflow not saved yet | warning | Steps | — |
  | `starter_permission`: the workflow asks one more CMS permission of whoever starts it, and its own person, whom every run nobody starts by hand acts as, does not hold it (`MishkaAutomation.Workflow.StarterPermission`) | warning | Before you publish | — |
  | `later_read`: a step reads one that has not run by then: it stands after it, or beside it in a group that runs together | warning | Steps | — |
  | `no_value`: a step (or a pipe's condition) reads a path under `steps.` that no step gives, such as a field an Extract step does not name (`MishkaAutomation.StepType.Output.gives?/3`) or one no record of a read has (`c:MishkaAutomation.StepType.lists/1`); a step whose values are not known in advance is left alone | warning | Steps | — |
  | `same_again`: a "Use a CMS tool" step makes a record whose own value (a post's slug) is the same words in every run, so the second run is refused there | warning | Steps | — |
  | `step_type`: no installed step type runs it | error | Steps | "Remove the step" |
  | `trigger_type`: no installed trigger type runs a start, so it never fires | warning | Before you publish | — |
  | `trigger_event`: a start names a CMS event no installed code fires (`MishkaAutomation.Triggers.Events.known?/1`) | warning | Before you publish | — |
  | `trigger_value`: a start's "Only when" compares a field with a value it never has (`MishkaAutomation.Triggers.Events.field_values/2`) | warning | Before you publish | — |
  | `trigger_field`: a start's "Only when" reads a field its event does not hand (`MishkaAutomation.Triggers.Events.field_paths/1`) | warning | Before you publish | — |
  | `no_join`: a Fan out or a For each has no Join in its own group, so every run fails there (`MishkaAutomation.Engine.Branches`) | error | Steps | — |
  | `no_role`: a step tells or asks a role no project has, which is read as publisher | warning | People | — |
  | `start_input`: a schedule, or an event whose fields are known, hands no value for an input every run needs, so it starts nothing | warning | Before you publish | — |
  | `trigger_loop`: a step may change what the workflow's own CMS event start listens on (its step type `writes` the event's resource), or sends a signal its own start listens on with no person's yes before it; not once the start chose "Starts it again" on purpose (`MishkaAutomation.Engine.Origin`) | warning | Before you publish | — |
  | `no_answer`: a webhook answers its caller with what the step "Answer the caller" hands out, and the workflow has no such step | warning | Before you publish | — |
  | `gather_unread`: a start gathers its events (`MishkaAutomation.Triggers.Gather`), and no For each goes through `input.items`, so the steps run once for all of them | warning | Before you publish | — |
  | `gather_less`: a start gathers more than twice the events one run can go through: its For each has an items limit, and each of its steps counts towards the run's step runs once for each event (`MishkaAutomation.Triggers.Gather.most/3`) | warning | Before you publish | — |
  | `list_less`: a For each takes a longer list than the workflow's own limit of step runs lets through | warning | Before you publish | — |
  | `own_address`: a "Call a web address" step calls the site's own host (`MishkaAutomation.Engine.Origin.own_address?/2`) at an address that does not keep the run's chain: not its webhooks, its hub or its API (`keeps_chain?/1`) | warning | Steps | — |
  | `input_field`: a step a CMS event's start reaches reads a field under `input.` the event does not hand | error | Steps | — |
  | `not_handed`: a step reads a value under `input.` that its start, such as a schedule, does not hand (`MishkaAutomation.Workflow.Handed`), so each of its runs would fail there: a publish is held and refused; or a start whose values nobody knows before they come, such as a webhook, and the workflow's inputs do not name what the steps read (beside other starts, only what a step they reach too reads), which holds nothing | warning | Steps; Before you publish | — |
  | `inputs`: the workflow's inputs are a shape `MishkaAutomation.Schema.builder/1` refuses (a name that is not small letters, a choice with no options…) | error | Before you publish | — |
  | `no_steps`: the workflow has no step | error | Steps | — |
  | `answers`: a step that asks a person names nobody | error | People | "Make me the answerer" |
  | `outside_unasked`: a step changes something outside, as its own settings make it (a GET only reads), no step asks a person, and the workflow's level lets it run alone (`MishkaAutomation.Trust.Gate`) | warning | People | — |
  | `waits_each_time`: something other than a person starts it (a schedule, an event), and at its level a person lets some of its steps go in each run, named | note | People | — |
  | `no_mail`: a step sends an email and the site has no mail provider | warning | Steps | — |
  | `mail_nobody`: a "Send an email" step names only people and roles, and none of them has a confirmed address on the site (`MishkaAutomation.StepType.SendEmail.Recipients.nobody/3`), so every run would fail there: a publish is held and refused | warning | Steps | — |
  | `repeat_unsafe`: a step that may reach its receiver twice (`MishkaAutomation.StepType.repeat/1` is `:keyed`, it sends something out: its `effect` is not `:none`, and its receiver is not marked as honouring its key) is tried more than once; an `:unsafe` step is not one, since the engine tries it once whatever its retry says | warning | Steps | "Try it once" |
  | `empty_group`: a group holds no step at any depth (`MishkaAutomation.Workflow.Draft.filled/2`), nor a trigger, and its pipes split or join | error | Groups and pipes | "Remove the group", with the empty groups inside it (never a start's) |
  | `empty_group`: an empty group a run skips (`MishkaAutomation.Workflow.Draft.skipped?/2`), or one inside another | warning | Groups and pipes | "Remove the group" |
  | `unreached`: nothing leads into a group | error | Groups and pipes | "Connect it" (from the group before it; for a group inside another, into the group on the canvas holding it) |
  | `start_alone`: the main start's group holds no step and no pipe leaves it, so the canvas does not show where a run begins (`MishkaAutomation.Workflow.Draft.alone/1`) | warning | Groups and pipes | "Join them", from the start to the one group nothing leads to, or to where a run begins |
  | `loop_cap`: a loop has no cap, or one over the ceiling | error | Groups and pipes | "Cap it at 2" |
  | `pipe_rule`: a condition is half written | error | Groups and pipes | "Make it Otherwise" |
  | `pipe_kind`: a pipe's kind is unknown, or its fields do not fit it | error | Groups and pipes | "Make it Otherwise" |
  | `retry_permanent`: a retried group runs again a step that cannot be taken back | warning | Groups and pipes | — |
  | `no_way_out`: a group no pipe leaves, where a run ends | note | Groups and pipes | — |
  | `script`: a Run a Lua script step on a site that turned Lua off, one with no limits of its own, or one that asks for more than its site allows | warning | Steps | — |
  | `script`: a Lua script holds what looks like a key typed into its code, one row per line (`MishkaAutomation.Script.typed_keys/1`); a run's page shows the code of a step to whoever reads the run | warning | Steps | — |
  | `outside_words`: steps that ask a person at every level, since they send on or act by words somebody outside the site may have written (`MishkaAutomation.Guard.Ahead`), one row for all | note | People | — |
  | `trusted_start`: a webhook that starts it is a source the site trusts (`MishkaAutomation.Guard.Trusted`) | note | People | — |
  | `script`: a group's Done when expression is empty ("Its Done when is empty") or not one expression of its language ("Its Done when cannot be read") | error | Groups and pipes | — |
  | `script`: a loop's expression is empty ("Its loop is empty") or not one expression of its language ("Its loop cannot be read"), on its pipe | error | Groups and pipes | — |
  | `script`: a Lua script, a group's Lua Done when or a Lua loop calls what the `lua` sandbox refuses (`os.execute`, `io.open`, `require`…) or an action it may not call, one row per call (`MishkaAutomation.Script.refused_calls/2`) | warning | Steps, or Groups and pipes | — |
  | `script`: a group's Lua Done when or a Lua loop reads a name its place does not hand it (`MishkaAutomation.Script.Help.entries/2`) nor Lua has, one row per name (`MishkaAutomation.Script.Expression.unknown_names/2`) | warning | Groups and pipes | — |
  | `script`: a Done when or a loop in a script language other than Lua, where it runs (`MishkaAutomation.ScriptLanguage` `isolation`) | note | Groups and pipes | — |
  | `script`: a Done when or a loop in a script language a master has not turned on for the site (`MishkaAutomation.ScriptLanguages.on?/2`), which the save refuses too | error | Groups and pipes | — |
  | `memory_off`: the workflow runs in memory (its `run_mode`) on a site a master has not turned memory runs on for | error | Run mode | — |
  | `memory_waits`, `memory_asks`, `memory_step_type`, `memory_group`, `memory_trigger`, `memory_loop`, `memory_script`, `memory_retry`: in a workflow that runs in memory, a part that may not (`MishkaAutomation.Memory.Plan.findings/3`, the sentence its own); the person switches it to durable on its Settings tab | error | Run mode | — |
  | `answer_start`: a start answers a CMS event at once, and a step on its line waits (a person, a time, a coding agent, another workflow), or changes something while nothing there answers. It is the cause of the line's other findings and stands before every other error; where an event tells the same once it is done (`MishkaAutomation.Triggers.Events.told_after/1`) those are not told apart | error | Answer the caller | "Start once … instead", which starts on that event and reads its fields where it hands them; none when there is no such event |
  | `answer_durable`: a start answers a CMS event, and the workflow is durable, whose runs begin only after the action is done; a publish is refused. Told of a draft that does not build too | error | Answer the caller | "Run it in memory", on a site whose memory runs a master turned on, while no step of the draft waits, and `answer_start`'s own while nothing answers yet: a window that sets how the workflow runs (`MishkaAutomationWeb.Builder.FormWindow.RunInMemory`) |
  | `answer_time`, `answer_waits`, `answer_changes`, `answer_web`, `answer_none`, `answer_says`: a start answers a CMS event inside the action that asks, and a part of its line cannot (`MishkaAutomation.Triggers.Answering`, the sentence its own); a publish is refused. Of a draft that does not build only `answer_time` is told, since the others follow the built line | error | Answer the caller | — |
  | `answer_twice`: another live workflow of the site answers the same event, named when the person may see it; a publish is refused. Not told of a paused workflow, which a publish leaves paused | error | Answer the caller | — |
  | `answer_slow`: a step on such a line asks a model | warning | Answer the caller | — |
  | `type_off`: a step whose type the site turned off (`MishkaAutomation.Resources.Changes.StepTypesOn.off/2`), while there is something to publish: what is live runs on, and a publish is refused | warning | Steps | — |
  | `security_checks`: a step no longer runs the security checks its packs have it run in the live version (`MishkaAutomation.Evals.PackRule.lost/3`), while there is something to publish | warning | Steps | — |
  | `examples`: the workflow's examples stop its draft, or did not check it yet, while there is something to publish (`MishkaAutomation.Evals.Publish.by_examples/3`), where a publish waits for what the person decides in its window | warning | Before you publish | — |
  | `sandbox`: never tried in the sandbox, while there is something to publish | warning | Before you publish | "Try it now" (the Preview window) |
  | another extension's to-do item (`MishkaAutomation.Workflow.ToDo`), such as `ai_no_key` (no model answers an AI step) and `model_unsafe` (a model a step asks failed Safety, `MishkaAutomation.Evals.Safety.held/2`) | its own, error when it names none | its own | a `builder:audit:fixes` plugin's |

  "Before you publish" also holds four rows that sum the rest up, `:ok` when they pass and a
  `:note` saying how many findings below hold them back: every step has what it needs, every
  group has a way in and out, every loop has a cap, and no outside action goes without a person.

  A fix is offered only when one small change a person can undo clears its finding (an op or a
  few, one History row); a finding with none is chosen by its row, and the person fixes it in the
  Inspector. A finding about a setting names the Setup's field (`field`), so the row press puts
  the cursor in it: the setting's own field when the step's Setup draws one ("Code is required."
  a script's Code), else the settings box ("Prompt is required." the one whose first box is the
  prompt), and "Someone answers its cards" Who answers, a question with no field its Form, a rule
  path its Rules. Another extension adds a fix to any of these rules on `builder:audit:fixes`, and
  findings of its own on `builder:audit:checks`.

  The draft's own problems come from `MishkaAutomation.Workflow.Draft.definition/1`, which lists
  every one it can judge, not only the first. The `sandbox` row reads whether the workflow was
  tried, and `starter_permission` what it asks of whoever starts it: one query for both when the
  editor has a workflow open (`ctx.id`).
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Resource.Info
  alias MishkaAutomation.{BlockRule, PipeColour, PipeKind, Plugins, Shapes, StepType}
  alias MishkaAutomation.Builder.{Publishing, Typed}
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.{Origin, Walk}
  alias MishkaAutomation.Evals.{PackRule, Publish}
  alias MishkaAutomation.Guard.Trusted
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Hub.Rule
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.PipeKind.Always
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Resources.Changes.SaveDraft
  alias MishkaAutomation.Resources.Changes.StepTypesOn
  alias MishkaAutomation.ScriptLanguages
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Net.Inside
  alias MishkaAutomation.StepType.SendEmail.Recipients
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.{Rights, Stopped, Use}
  alias MishkaAutomation.Triggers.{Answering, Events, OnlyWhen}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Called, Circle, Draft, Handed, StarterPermission}
  alias MishkaAutomationWeb.Builder.{ConnectWindow, Document, Guard, Helpers, TriggerPart}
  alias MishkaAutomationWeb.Evals.PublishCheck
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Mail

  @doc """
  Every finding of the workflow `document` (the builder's plain maps): the four "Before you
  publish" rows, the draft's own problems pinned to the step, group or pipe each is about, what
  the Audit reads from the graph, and the open to-do items that stop a publish
  (`MishkaAutomation.Builder.Publishing.findings/2`).
  """
  @spec findings(map(), map()) :: [MishkaCmsCore.Builder.Kind.Document.problem()]
  def findings(document, ctx) do
    draft = Document.to_draft(document)
    filled = Draft.filled(draft["groups"], draft["steps"])
    empty = empty_groups(document, draft["pipes"], filled)
    flagged = MapSet.new(empty, & &1.container)

    found =
      document
      |> Document.saved_draft()
      |> problems(draft, Document.site_of(ctx))
      |> pinned(document, false)
      |> Enum.reject(&(&1.rule == "empty_group" and MapSet.member?(flagged, &1[:container])))
      |> Enum.uniq_by(&{&1.rule, &1.message, target(&1)})

    workflow = workflow(ctx)
    to_do = Publishing.findings(draft, Map.put(ctx, :site_id, Document.site_of(ctx)))

    alone = start_alone(draft, document)

    # Rows of one level stand in this order, so a start that is the cause of others comes first.
    {starts, answers} = answering(draft, ctx, workflow)

    own =
      starts ++
        unasked(found, to_do) ++
        empty ++
        alone ++
        to_do ++
        outside_unasked(draft, workflow, Document.site_of(ctx)) ++
        from_outside(draft, Document.site_of(ctx), ctx[:id]) ++
        waits_each_time(draft, workflow, Document.site_of(ctx)) ++
        no_mail(draft, Document.site_of(ctx)) ++
        mail_nobody(draft, Document.site_of(ctx), ctx[:id], workflow) ++
        repeat_unsafe(draft) ++
        ways_out(document, alone ++ found, filled) ++
        never_allowed(draft, Document.site_of(ctx)) ++
        inside_address(draft, workflow) ++
        no_connection(draft, Document.site_of(ctx), workflow) ++
        called_stopped(draft, Document.site_of(ctx), ctx[:id], workflow) ++
        called_circle(draft, Document.site_of(ctx), ctx[:id]) ++
        machine_off(draft, Document.site_of(ctx), workflow) ++
        tool_rights(draft, document, Document.site_of(ctx), ctx, workflow) ++
        same_again(draft, document, Document.site_of(ctx)) ++
        scripts(draft, ctx) ++
        script_loops(document, ctx) ++
        paths(document) ++
        memory(draft, ctx, workflow) ++
        answers ++
        starter_permission(workflow) ++
        before_publish(document, draft, to_do, ctx, workflow)

    checklist(own) ++ own
  end

  # A step that asks a person and names nobody is one finding, "Someone answers its cards" with
  # its fix, not that one and its setting's own "Answered by is required." too.
  defp unasked(found, to_do) do
    asked = for %{rule: "answers", node: node} <- to_do, into: MapSet.new(), do: node
    Enum.reject(found, &(&1.rule == "answers" and MapSet.member?(asked, &1[:node])))
  end

  # The draft's problems with the rule each error names (`Draft`'s and `Definition`'s errors carry
  # it where they can); its warnings when it builds, and
  # those of its starts beside its errors when it does not.
  defp problems(saved, draft, site_id) do
    case Draft.definition(saved) do
      {:ok, definition} ->
        Enum.map(Draft.warnings(draft, definition, site_id) ++ not_handed(definition), &warning/1)

      {:error, errors} ->
        Enum.flat_map(errors, &listed/1) ++ Enum.map(Draft.start_warnings(draft), &warning/1)
    end
  end

  defp not_handed(definition) do
    for found <- Handed.findings(definition) do
      found
      |> Map.take([:message, :suggestion, :holds?])
      |> Map.put(:rule, "not_handed")
      |> Map.merge(if(found.id, do: %{step: found.id}, else: %{trigger: found.trigger}))
    end
  end

  defp warning(found),
    do:
      found
      |> Value.string_keys()
      |> Map.put("warning", true)
      |> Map.put_new("rule", "retry_permanent")

  defp listed(error) do
    rule = error[:rule]
    Enum.map(DraftChange.listed([error]), &Map.put(&1, "rule", rule))
  end

  @doc """
  The draft's own problems (`MishkaAutomation.Resources.Changes.Draft.problems/1`, string or atom
  keys, as `save/2` hands them back) as findings pinned to the step, group or pipe of `document`
  each names, with their rule, group, detail, suggestion and fixes. A problem that names no rule
  (one stored on the workflow) gets the one its place says.

  A step's or a group's problem is led by its name ("Fetch the page: URL is required."), since
  `save/2`'s list is read away from the canvas, unless the sentence names its group already
  ("Nothing leads to the group Review. …"). The Audit's own findings (`findings/2`) leave the
  lead out: its row already names the part.
  """
  @spec pinned([map()], map()) :: [MishkaCmsCore.Builder.Kind.Document.problem()]
  def pinned(problems, document), do: pinned(problems, document, true)

  defp pinned(problems, document, lead?) do
    at = document |> places() |> Map.put(:lead?, lead?)

    Enum.map(problems, fn problem ->
      problem = Value.string_keys(problem)
      rule = rule(problem, at)

      %{message: problem["message"], level: level(problem), rule: rule}
      |> pin(problem, at)
      |> described(rule, problem, at)
    end)
  end

  defp places(document) do
    nodes = Map.new(document.nodes, &{Helpers.field(&1, :id), &1})

    pipes =
      document.edges
      |> Enum.map(&Helpers.field(&1, :id))
      |> Enum.with_index(1)
      |> Map.new(fn {id, n} -> {n, id} end)

    triggers =
      document.nodes
      |> Enum.map(&plain/1)
      |> TriggerPart.ordered()
      |> Enum.with_index(1)
      |> Map.new(fn {node, n} -> {n, node["id"]} end)

    %{
      names: Map.new(document.containers, &{Helpers.field(&1, :id), Helpers.field(&1, :label)}),
      nodes: nodes,
      steps: Map.new(nodes, fn {id, node} -> {id, Helpers.field(node, :label)} end),
      pipes: pipes,
      triggers: triggers,
      edges: Map.new(document.edges, &{Helpers.field(&1, :id), &1}),
      document: document
    }
  end

  defp level(%{"warning" => true}), do: :warning
  defp level(_problem), do: :error

  defp rule(%{"rule" => rule} = problem, at) when is_binary(rule), do: refined(rule, problem, at)
  defp rule(%{"warning" => true}, _at), do: "retry_permanent"

  defp rule(%{"step" => step, "field" => "answered_by"}, _at) when is_binary(step),
    do: "answers"

  defp rule(%{"step" => step, "field" => field}, _at)
       when is_binary(step) and field not in ~w(steps groups pipes),
       do: "step_setting"

  defp rule(%{"step" => _step}, _at), do: "step"
  defp rule(%{"pipe" => _pipe}, _at), do: "pipe"
  defp rule(%{"group" => _group}, _at), do: "group"
  defp rule(%{"field" => "steps"}, _at), do: "no_steps"
  defp rule(%{"field" => "inputs" <> _path}, _at), do: "inputs"
  defp rule(_problem, _at), do: "draft"

  defp refined("step_check", %{"step" => step}, at) do
    case node_type(at, step) do
      "question" -> "question_form"
      _other -> "step_check"
    end
  end

  # A rule path of a pipe's condition (a step the draft made) is said on its pipe, as a pipe's.
  defp refined("rule_path", %{"step" => step}, _at) when is_binary(step), do: "rule_path"
  defp refined("rule_path", problem, at), do: problem |> Map.delete("rule") |> rule(at)

  defp refined(rule, _problem, _at), do: rule

  defp pin(found, %{"step" => step} = problem, %{steps: steps} = at) when is_binary(step) do
    found
    |> Map.put(:node, step)
    |> named(problem, Map.get(steps, step) || step, at)
  end

  defp pin(found, %{"trigger" => n}, %{triggers: triggers}) when is_map_key(triggers, n),
    do: Map.put(found, :node, triggers[n])

  defp pin(found, %{"pipe" => _n, "group" => group}, _at) when is_binary(group),
    do: Map.put(found, :container, group)

  defp pin(found, %{"pipe" => n}, %{pipes: pipes}) when is_map_key(pipes, n),
    do: Map.put(found, :edge, pipes[n])

  defp pin(found, %{"group" => group}, %{names: names} = at) when is_binary(group) do
    name = Map.get(names, group, group)
    found = Map.put(found, :container, group)

    case String.contains?(found.message, name) do
      true -> found
      false -> led(found, name, at)
    end
  end

  defp pin(found, _problem, _at), do: found

  defp named(found, %{"field" => field}, name, at) when field not in ~w(steps groups pipes),
    do: led(found, name, at)

  defp named(found, _problem, _name, _at), do: found

  defp led(found, name, %{lead?: true}),
    do:
      Map.put(found, :message, gettext("{$part}: {$message}", part: name, message: found.message))

  defp led(found, _name, _at), do: found

  defp described(found, "step_setting", problem, at) do
    found
    |> focus(problem, at)
    |> Map.merge(%{
      group: steps_group(),
      detail: gettext("A run cannot start this step until it is set."),
      suggestion: gettext("Open the step and fill it in its setup.")
    })
    |> with_fixes(default_fix(problem, at))
  end

  defp described(found, "question_form", _problem, at) do
    fixes =
      case form_fields(at, found[:node]) do
        [] -> [%{fix: "add_field", label: gettext("Add an answer field")}]
        _fields -> []
      end

    found
    |> Map.merge(%{
      field: "form_fields",
      group: steps_group(),
      detail:
        gettext(
          "A person answers a question through its form, and the run reads the answer from it."
        ),
      suggestion: gettext("Give its Form at least one field, and say what a timeout does.")
    })
    |> with_fixes(fixes)
  end

  defp described(found, "step_type", _problem, _at) do
    found
    |> Map.merge(%{
      group: steps_group(),
      detail: gettext("No installed extension runs this kind of step, so a run would stop here."),
      suggestion: gettext("Install the extension it comes from, or remove the step.")
    })
    |> with_fixes([%{fix: "remove", label: gettext("Remove the step")}])
  end

  defp described(found, "unreached", problem, at) do
    group = problem["group"] || node_group(at, found[:node])
    top = group && outermost(at.document, group)

    found
    |> then(&if(group, do: Map.put(&1, :container, group), else: &1))
    |> Map.merge(%{
      group: groups_group(),
      detail: gettext("No pipe leads into its group, so a run never gets here."),
      suggestion: unreached_suggestion(at.document, group, top)
    })
    |> with_fixes(connect_fix(at.document, top))
  end

  defp described(found, "loop_cap", _problem, _at) do
    fixes =
      case found[:edge] do
        nil -> []
        _edge -> [%{fix: "cap", label: gettext("Cap it at {$n}", n: loop_cap())}]
      end

    found
    |> Map.merge(%{
      group: groups_group(),
      detail:
        MishkaAutomation.Workflow.Draft.loop_words(Defaults.loop_ceiling()) <>
          " " <> gettext("So no run goes round forever."),
      suggestion: gettext("Give the loop a cap in the pipe's Inspector.")
    })
    |> with_fixes(fixes)
  end

  defp described(found, rule, _problem, _at) when rule in ["pipe_rule", "pipe_kind"] do
    found
    |> Map.merge(%{
      group: groups_group(),
      detail: pipe_detail(rule),
      suggestion: gettext("Finish it in the pipe's Inspector, or make it always.")
    })
    |> with_fixes(always_fix(found))
  end

  defp described(found, "retry_permanent", _problem, _at) do
    Map.merge(found, %{
      group: groups_group(),
      detail: gettext("A retry runs the whole group again, this step and its effect included."),
      suggestion: gettext("Move the step to a group of its own, or turn the retry off."),
      fixes: []
    })
  end

  defp described(found, "rule_path", _problem, _at),
    do:
      Map.merge(found, %{
        field: "rules",
        group: steps_group(),
        detail:
          gettext(
            "A run holds input, what the trigger brought, and steps, what each step handed on; a rule that reads anything else never holds."
          ),
        suggestion: gettext("Start the rule's value with input. or steps. in its Setup."),
        fixes: []
      })

  defp described(found, "line_read", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "A run walks only its own trigger's line, so a step it never passes has handed nothing on."
          ),
        suggestion:
          gettext(
            "Read a step every trigger's line passes, or move the read before the lines meet."
          ),
        fixes: []
      })

  defp described(found, "inner_read", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "A for-each group runs its steps once per item and keeps each item's answers apart, so a step outside it finds none of them under the step's own name."
          ),
        suggestion:
          gettext(
            "Read the group's list of items through its last step, as the sentence says, or move the read into the group."
          ),
        fixes: []
      })

  defp described(found, "no_value", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "A path that no step gives is empty in a run: a text is written without it, and a rule on it does not hold."
          ),
        suggestion:
          gettext(
            "Pick the value with \"+ Value from a step\", which lists what the steps before this one give."
          ),
        fixes: []
      })

  defp described(found, "later_read", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "A step reads what the steps before it handed on. One after it, or beside it in a group that runs together, has handed nothing on yet."
          ),
        suggestion:
          gettext("Move the step or the group that is read before the one that reads it."),
        fixes: []
      })

  defp described(found, "no_path", problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext("Only the ends with a path go on. On any other the run ends at this step."),
        suggestion:
          gettext(
            "Put the step last in its group and add a pipe from the group for each of these ends, or say that the run may end there."
          ),
        ends: problem["ends"] || [],
        fixes: [%{fix: "ends", label: gettext("It may end there")}]
      })

  defp described(found, "own_address", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "A call to this site's webhook, its hub or its API carries the run's place in a chain of workflows, so the site's limit stops a loop. Another address of the site does not, so a workflow its change starts may start this one again."
          ),
        suggestion:
          gettext(
            "Call another workflow with a \"Run another workflow\" step or send a signal, or call the site's webhook or its API."
          ),
        fixes: []
      })

  defp described(found, "input_field", _problem, _at),
    do:
      Map.merge(found, %{
        field: "rules",
        group: steps_group(),
        detail:
          gettext(
            "A run started by a CMS event holds in input only the fields that event hands, so a read of any other never holds."
          ),
        suggestion:
          gettext("Read one of the fields the trigger's event lists, under input., in the Setup."),
        fixes: []
      })

  defp described(found, "not_handed", %{"holds?" => holds?} = problem, _at),
    do:
      Map.merge(found, %{
        holds: holds?,
        group: if(holds?, do: steps_group(), else: publish_group()),
        detail:
          if(holds?,
            do: gettext("Each run of this start would fail at this step."),
            else:
              gettext(
                "A run it starts without them fails at the step that reads the missing one."
              )
          ),
        suggestion: problem["suggestion"],
        fixes: []
      })

  defp described(found, "trigger_event", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "Nothing installed fires this event, so nothing starts a run from it: a typo, or an extension that is not installed."
          ),
        suggestion:
          gettext(
            "Pick the event again in the trigger's Setup, or install the extension it comes from."
          ),
        fixes: []
      })

  defp described(found, "trigger_value", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            ~s|The event comes, and its condition reads another value than the ones this field has: with "is", no event ever starts a run; with "is not", every one does.|
          ),
        suggestion: gettext("Write one of its values in the trigger's Only when."),
        fixes: []
      })

  defp described(found, "trigger_field", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            ~s|The event comes without this field, so the condition compares nothing: with "is", no event ever starts a run; with "is not", every one does.|
          ),
        suggestion: gettext("Write one of the event's fields in the trigger's Only when."),
        fixes: []
      })

  defp described(found, "start_input", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "Each time it is due, the run is refused for the missing value. A person who starts it by hand is asked for it."
          ),
        suggestion: gettext("Give the input a default, make it optional, or remove this start."),
        fixes: []
      })

  defp described(found, "no_join", _problem, _at),
    do:
      Map.merge(found, %{
        group: steps_group(),
        detail:
          gettext(
            "It splits the run into branches, and the Join of the same group brings them together again."
          ),
        suggestion:
          gettext(
            "Add a Join step to the same group after it, or remove it and set the group to Together or For each item, which joins by itself."
          ),
        fixes: []
      })

  defp described(found, "no_role", _problem, _at),
    do:
      Map.merge(found, %{
        group: people_group(),
        detail:
          gettext(
            "A role nobody knows is read as publisher, so others are told or asked than it says."
          ),
        suggestion: gettext("Pick the role again in the step's Setup, or name a person."),
        fixes: []
      })

  defp described(found, "no_answer", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "A caller is told only what an Answer the caller step hands out, never what the run read or did."
          ),
        suggestion:
          gettext(
            "Add the step Answer the caller where the answer is known, or let the webhook answer at once that the run started."
          ),
        fixes: []
      })

  defp described(found, "gather_unread", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "A run of a start that gathers holds up to {$count} events as a list. A For each group runs its steps once for each of them.",
            count: Localized.number(MishkaAutomation.Triggers.Gather.plan(%{}).most)
          ),
        suggestion:
          gettext(
            "Put the steps in a For each group that goes through input.items, where item is one event, or switch Gather events off."
          ),
        fixes: []
      })

  defp described(found, "gather_less", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "A run makes only so many step runs, and every step of the For each runs once for each event. The other events wait for the next run."
          ),
        suggestion:
          gettext("Nothing is lost. Fewer steps in the For each let one run hold more events."),
        fixes: []
      })

  defp described(found, "list_less", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "Every step of the For each makes a step run for each item. A longer list fails the run as the For each begins, before any item is touched."
          ),
        suggestion:
          gettext(
            "Take the limit of step runs out of the workflow, raise it, or give the For each a smaller items limit."
          ),
        fixes: []
      })

  defp described(found, "trigger_loop", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "A run's own change does not start its workflow again, and a chain of workflows that start each other stops at the site's limit (Settings, Limits). A signal starts it again until the site's limit of signals in a row."
          ),
        suggestion:
          gettext(
            "Leave it as it is, or, only if the workflow should start itself again, choose \"Starts it again\" under A change its own run makes in the trigger's Setup."
          ),
        fixes: []
      })

  defp described(found, "trigger_type", _problem, _at),
    do:
      Map.merge(found, %{
        group: publish_group(),
        detail:
          gettext(
            "Each kind of start is run by an installed extension; with none for this one, nothing starts a run from it."
          ),
        suggestion:
          gettext("Install the extension it comes from, or change the start to another kind."),
        fixes: []
      })

  defp described(found, "answers", _problem, _at),
    do:
      Map.merge(found, %{
        field: "answered_by",
        group: people_group(),
        detail: gettext("Only the people it names may answer its card."),
        suggestion: gettext("Name a person or a role in Who answers."),
        fixes: []
      })

  defp described(found, "inputs", _problem, _at),
    do:
      Map.merge(found, %{
        message: gettext("What a run starts with: {$message}", message: found.message),
        group: publish_group(),
        detail:
          gettext(
            "The workflow's inputs are the values a run starts with; a shape that does not hold together cannot be checked."
          ),
        suggestion:
          gettext(
            "Fix the field in the Workflow tab, under What a run starts with, or in the Code view."
          ),
        fixes: []
      })

  defp described(found, rule, _problem, _at) when rule in ["step", "step_check", "no_steps"],
    do: Map.merge(found, %{group: steps_group(), fixes: []})

  defp described(found, _rule, _problem, _at),
    do: Map.merge(found, %{group: groups_group(), fixes: []})

  defp pipe_detail("pipe_rule"),
    do: gettext("Half a rule cannot be checked, so a run cannot tell which way to go.")

  defp pipe_detail("pipe_kind"),
    do: gettext("What the pipe holds does not fit the kind of pipe it is.")

  defp with_fixes(found, fixes), do: Map.put(found, :fixes, fixes)

  # The Setup's gervaz field a row press puts the cursor in: a person step's prompt is the first
  # box of its settings (`MishkaAutomation.Builder.AskSetup`).
  # The Setup field a row press puts the cursor in: the setting's own field when the step type's
  # Setup form draws one by that name (a script's Code), else the box holding the other settings
  # (`settings`, as the default Setup and Ask a question's are).
  defp focus(found, %{"step" => step, "field" => field}, at)
       when is_binary(step) and is_binary(field) do
    names = at |> node_type(step) |> setup_fields()

    cond do
      field in names -> Map.put(found, :field, field)
      "settings" in names -> Map.put(found, :field, "settings")
      true -> found
    end
  end

  defp focus(found, _problem, _at), do: found

  defp setup_fields(type) do
    module =
      case Plugins.fetch(:step_types, type) do
        {:ok, module} -> module
        :error -> nil
      end

    module
    |> Typed.setup_form()
    |> MishkaGervaz.ResourceInfo.form_fields()
    |> Enum.map(&to_string(&1.name))
  end

  # An empty default is nothing to fill in, and would take away what is written there.
  defp default_fix(%{"step" => step, "field" => key}, at) when is_binary(step) do
    case setting_default(node_type(at, step), key) do
      empty when empty in [nil, "", [], %{}] -> []
      _default -> [%{fix: "default", label: gettext("Fill the default")}]
    end
  end

  defp default_fix(_problem, _at), do: []

  defp always_fix(%{edge: edge}) when is_binary(edge),
    do: [%{fix: "always", label: PipeKind.make_words(Always)}]

  defp always_fix(_found), do: []

  defp unreached_suggestion(_document, group, group),
    do: gettext("Draw a pipe into its group, or remove what is not needed.")

  defp unreached_suggestion(document, _group, top),
    do:
      gettext(
        "Draw a pipe into {$top}, the group on the canvas it runs inside, or remove what is not needed.",
        top: label(document, top)
      )

  # The group on the canvas the group `id` sits inside at any depth, or `id` itself: a group
  # inside another has no pipes, so a pipe into it goes into that one.
  defp outermost(document, id), do: outermost(document, id, MapSet.new([id]))

  defp outermost(document, id, seen) do
    parent =
      Enum.find_value(
        document.containers,
        &(Helpers.field(&1, :id) == id && Helpers.field(&1, :parent))
      )

    case parent in [nil, ""] or MapSet.member?(seen, parent) do
      true -> id
      false -> outermost(document, parent, MapSet.put(seen, parent))
    end
  end

  defp label(document, id),
    do:
      Enum.find_value(
        document.containers,
        id,
        &(Helpers.field(&1, :id) == id && Helpers.field(&1, :label))
      )

  defp connect_fix(_document, nil), do: []

  defp connect_fix(document, group) do
    case before(document, group) do
      nil -> []
      _from -> [%{fix: "connect", label: gettext("Connect it")}]
    end
  end

  defp empty_groups(document, pipes, filled) do
    starts = start_groups(document)

    for container <- document.containers,
        id = Helpers.field(container, :id),
        empty?(document, id, filled) do
      start? = MapSet.member?(starts, id)

      start?
      |> empty_group(inner?(container) or Draft.skipped?(id, pipes))
      |> Map.merge(%{
        rule: "empty_group",
        group: groups_group(),
        container: id,
        suggestion: gettext("Add a step from the Library, or remove the group."),
        fixes: remove_group_fix(start?)
      })
    end
  end

  defp empty_group(false, true),
    do: %{
      level: :warning,
      message: gettext("Empty group: skipped when it runs"),
      detail:
        gettext("It holds no step, so a run goes straight on past it. Its rules do nothing.")
    }

  defp empty_group(_start?, _skipped?),
    do: %{
      level: :error,
      message: gettext("No steps yet"),
      detail: gettext("A run that comes into this group finds nothing to do.")
    }

  defp start_alone(draft, document) do
    case Draft.alone(draft) do
      nil ->
        []

      %{start: start, begins: begins} = alone ->
        [
          %{
            rule: "start_alone",
            level: :warning,
            group: groups_group(),
            container: start,
            message: gettext("No pipe leaves the start"),
            detail: where_it_begins(label(document, begins), led_to(alone) == begins),
            suggestion: gettext("Join it to {$group}.", group: label(document, led_to(alone))),
            fixes: [%{fix: "join", label: gettext("Join them")}]
          }
        ]
    end
  end

  defp where_it_begins(group, true),
    do:
      gettext("A run begins at {$group} all the same, and the canvas does not show it.",
        group: group
      )

  defp where_it_begins(group, false),
    do:
      gettext("A run would begin at {$group}, only because that group was made first.",
        group: group
      )

  # Where the start surely leads: the one group nothing leads to, else where a run begins.
  defp led_to(%{unled: [group]}), do: group
  defp led_to(%{begins: group}), do: group

  defp remove_group_fix(true), do: []
  defp remove_group_fix(false), do: [%{fix: "remove", label: gettext("Remove the group")}]

  # No step anywhere inside it (`Draft.filled/2`), nor a trigger of its own.
  defp empty?(document, id, filled) do
    not MapSet.member?(filled, id) and
      not Enum.any?(document.nodes, &(Helpers.field(&1, :container) == id))
  end

  defp inner?(container), do: Helpers.field(container, :parent) not in [nil, ""]

  # How many groups the group `id` sits inside: an empty group goes after the groups inside it.
  defp depth(document, id) do
    case Enum.find(document.containers, &(Helpers.field(&1, :id) == id)) do
      nil -> 0
      container -> parent_depth(document, Helpers.field(container, :parent))
    end
  end

  defp parent_depth(_document, parent) when parent in [nil, ""], do: 0
  defp parent_depth(document, parent), do: 1 + depth(document, parent)

  # At level 1 to 3 the level gate itself asks before such a step, so only level 4 lets it run alone.
  defp outside_unasked(draft, workflow, site_id) do
    steps = List.wrap(draft["steps"])
    level = (workflow && workflow.level) || 1

    case Enum.any?(steps, &(info(&1["type"], :kind) == :human)) do
      true ->
        []

      false ->
        for step <- steps,
            Walk.review(step) != "before",
            facts = Gate.of(step, site_id),
            Gate.kind(facts) in ["outside", "permanent"],
            Gate.cell(own_level(draft, step, level), facts) == :after do
          %{
            rule: "outside_unasked",
            level: :warning,
            group: people_group(),
            node: step["id"],
            message: gettext("Reaches outside with nobody asked"),
            detail:
              gettext(
                "It changes something outside this app, and at level 4 no person is asked before it runs."
              ),
            suggestion:
              gettext(
                "Add an approval before it or lower the workflow's level, if a person should say yes first."
              ),
            fixes: []
          }
        end
    end
  end

  # What words from outside change, its trusted sources read once.
  defp from_outside(draft, site_id, workflow_id) do
    trusted = Trusted.of(draft, site_id, workflow_id)
    trusted_starts(trusted) ++ outside_words(draft, site_id, trusted)
  end

  # One finding for the workflow, at its first such step, with the others named.
  defp outside_words(draft, site_id, trusted) do
    asking = Guard.asking(draft, site_id, trusted)

    case for(%{"id" => id} = step <- List.wrap(draft["steps"]), id in asking, do: step) do
      [] ->
        []

      [first | _more] = steps ->
        [
          %{
            rule: "outside_words",
            level: :note,
            group: people_group(),
            node: first["id"],
            message: gettext("Asks first, for words from outside the site"),
            detail:
              gettext(
                "Somebody outside the site may have written what these steps use, so a person looks first, at every level: {$steps}.",
                steps: Enum.map_join(steps, ", ", &(&1["name"] || &1["id"]))
              ),
            suggestion:
              gettext(
                "To let one run alone, hand it a sorted answer (a label, a yes or no, a number, a date) instead of the text."
              ),
            fixes: []
          }
        ]
    end
  end

  defp trusted_starts(%{starts: starts}) do
    for {key, title} <- starts do
      memory_target(
        %{
          rule: "trusted_start",
          level: :note,
          group: people_group(),
          message: gettext("\"{$title}\" is a trusted source", title: title),
          detail:
            gettext(
              "What it sends is treated as your own words. If customers can write into it, a note or a name, turn trust off on its card."
            ),
          suggestion: gettext("Its card is on the workflow's Triggers tab."),
          fixes: []
        },
        %{trigger: key}
      )
    end
  end

  # Nobody sits there when a schedule or an event starts it, so it is said before it waits.
  defp waits_each_time(draft, workflow, site_id) do
    level = (workflow && workflow.level) || 1
    steps = List.wrap(draft["steps"])
    asks = Enum.filter(steps, &(info(&1["type"], :kind) == :human))

    held =
      for step <- steps,
          step not in asks,
          Gate.cell(own_level(draft, step, level), Gate.of(step, site_id)) == :wait,
          not Enum.any?(asks, &after?(draft, &1, step)),
          do: "\"#{step["name"] || step["id"]}\""

    by_itself? = Enum.any?(List.wrap(draft["triggers"]), &(&1["type"] not in [nil, "manual"]))
    if by_itself? and held != [], do: [waits_at(held)], else: []
  end

  defp waits_at(held),
    do: %{
      rule: "waits_each_time",
      level: :note,
      group: people_group(),
      message: gettext("Each run waits for a person at {$steps}", steps: first_of(held)),
      detail:
        gettext(
          "It starts by itself, and at its level a person lets these steps go, in every run."
        ),
      suggestion:
        gettext(
          "Let them go on the Decisions page. Once its runs went well, ask on its Trust tab to go up a level: then it does more by itself."
        ),
      fixes: []
    }

  defp first_of([_one, _two, _three, _four | _more] = held),
    do:
      gettext("{$steps} and {$count} more",
        steps: held |> Enum.take(3) |> Enum.join(", "),
        count: length(held) - 3
      )

  defp first_of(held), do: Enum.join(held, ", ")

  # Whether `step` runs after `asks`, whose yes then lets it go (`Gate.covered?/4`).
  defp after?(draft, %{"group" => group} = asks, %{"group" => group} = step) do
    ids = for %{"group" => ^group, "id" => id} <- draft["steps"], do: id
    Enum.find_index(ids, &(&1 == asks["id"])) < Enum.find_index(ids, &(&1 == step["id"]))
  end

  defp after?(draft, asks, step),
    do: step["group"] in led_to([asks["group"]], List.wrap(draft["pipes"]), [])

  defp led_to([], _pipes, seen), do: seen

  defp led_to([group | rest], pipes, seen) do
    next = for %{"from" => ^group, "to" => to} <- pipes, to not in seen, uniq: true, do: to
    led_to(rest ++ next, pipes, next ++ seen)
  end

  # The lowest of the workflow's level and those of the groups the step is in, as the engine takes it.
  defp own_level(draft, step, level) do
    groups = Map.new(List.wrap(draft["groups"]), &{&1["key"], &1})

    step["group"]
    |> Stream.iterate(&(groups[&1] || %{})["parent"])
    |> Stream.take(map_size(groups) + 1)
    |> Enum.reduce(level, &min(&2, (groups[&1] || %{})["level"] || &2))
  end

  defp no_mail(draft, site_id) do
    sends = for %{"type" => "cms.send_email", "id" => id} <- List.wrap(draft["steps"]), do: id

    if sends == [] or is_nil(site_id) or Mail.configured?(site_id) do
      []
    else
      for id <- sends do
        %{
          rule: "no_mail",
          level: :warning,
          group: steps_group(),
          node: id,
          message: gettext("This site sends no email yet"),
          detail: gettext("Its emails are not delivered until the site has a mail provider."),
          suggestion: gettext("An admin sets one up in the CMS, under Settings, Email."),
          fixes: []
        }
      end
    end
  end

  # An email step that names only people and roles, none of whom can be written to.
  defp mail_nobody(_draft, nil, _workflow_id, _workflow), do: []

  defp mail_nobody(draft, site_id, workflow_id, workflow) do
    for found <- Recipients.nobody(draft, site_id, workflow_id) do
      %{
        rule: "mail_nobody",
        level: :warning,
        holds: true,
        group: steps_group(),
        node: found.id,
        message: found.message,
        detail:
          gettext(
            "None of the people it names has a confirmed address on this site, so every run would fail at this step."
          ) <> " " <> held_back(workflow),
        suggestion: found.suggestion,
        fixes: []
      }
    end
  end

  # A step tried more than once (its retries; 3 when not set) whose repeat may reach its receiver
  # twice: it sends a key the receiver may not honour. The engine tries an `:unsafe` step once
  # (`MishkaAutomation.Engine.Walk`), so it is none.
  defp repeat_unsafe(draft) do
    for step <- List.wrap(draft["steps"]),
        StepType.repeat(step) == :keyed,
        sends?(step),
        get_in(step, ["settings", "receiver"]) != "honours",
        tries(step) > 1 do
      %{
        rule: "repeat_unsafe",
        level: :warning,
        group: steps_group(),
        node: step["id"],
        message: gettext("May reach its receiver twice"),
        detail:
          gettext(
            "It is tried again after a failure, and its receiver may do the work twice when it does not honour the step's key."
          ),
        suggestion:
          gettext(
            "Try it once, mark its receiver as honouring the key, or add a question before it. How to check a receiver: {$guide}",
            guide: StepType.repeat_guide()
          ),
        fixes: [%{fix: "once", label: gettext("Try it once")}]
      }
    end
  end

  # A step that changes nothing outside the workflow, such as one that asks a model, has no
  # receiver: a second try costs again, and does nothing twice.
  defp sends?(%{"type" => type}), do: info(type, :effect) != :none
  defp sends?(_no_type), do: true

  defp tries(step), do: get_in(step, ["retry", "max_attempts"]) || 3

  # Run mode (#142, ADR 0017): a workflow that runs in memory, every step that may not, with the
  # sentence `MishkaAutomation.Memory.Plan.findings/3` gives, and the site's switch. A publish
  # refuses the same. A draft that does not build has its own findings already.
  defp memory(draft, ctx, %{run_mode: :memory, level: level}) do
    site_id = Document.site_of(ctx)

    found =
      case Draft.definition(draft, site_id, run_mode: :memory) do
        {:ok, definition} ->
          definition
          |> MishkaAutomation.Workflow.Definition.dump()
          |> MishkaAutomation.Memory.Plan.findings(site_id,
            level: level,
            retry: own_retries(draft),
            workflow_id: ctx[:id]
          )

        {:error, _errors} ->
          []
      end

    memory_off(site_id) ++ memory_pipeline(site_id) ++ Enum.map(found, &memory_row/1)
  end

  defp memory(_draft, _ctx, _workflow), do: []

  # How it runs is the workflow's own, set on its Settings tab: the draft never says it.
  defp run_mode(%{run_mode: mode}), do: mode
  defp run_mode(nil), do: :durable

  defp own_retries(draft),
    do:
      for(
        %{"id" => id, "retry" => %{"max_attempts" => _tries} = retry} <- List.wrap(draft["steps"]),
        into: %{},
        do: {id, retry}
      )

  # The starts that answer a CMS event (#146): `{causes, others}`. A start that cannot do what its line
  # asks is one row, the cause, with what on the line cannot be there while an action waits beside it.
  defp answering(draft, ctx, workflow) do
    site_id = Document.site_of(ctx)
    found = answering_found(draft, site_id, run_mode(workflow))
    taken = found |> Enum.map(&elem(&1, 0)) |> answered_already(site_id, workflow, ctx)
    steps = List.wrap(draft["steps"])

    memory =
      {MishkaAutomation.Memory.on?(site_id), Enum.any?(steps, &Answering.waits?(&1["type"]))}

    {causes, others} =
      found
      |> Enum.map(fn {{key, _event, _timeout_ms} = start, own} ->
        caused(start, own ++ Enum.filter(taken, &(&1.trigger == key)), steps)
      end)
      |> Enum.unzip()

    rows = others |> Enum.concat() |> Answering.once() |> Enum.map(&answering_row(&1, memory))
    {Enum.concat(causes), rows}
  end

  # Of a draft that does not build, a step is on a start's line for sure when that is the only start.
  defp answering_found(draft, site_id, mode) do
    case Draft.definition(draft, site_id, run_mode: mode) do
      {:ok, definition} ->
        Answering.by_start(definition, site_id)

      {:error, _errors} ->
        triggers = List.wrap(draft["triggers"])

        steps = if match?([_only], triggers), do: List.wrap(draft["steps"]), else: []
        held = Answering.held(steps, site_id)

        for start <- Answering.starts(triggers),
            do: {start, Answering.start_findings([start], to_string(mode), site_id) ++ held}
    end
  end

  # A step that waits, or one that changes something with no answer anywhere, says that the person
  # wanted to start once the thing is done. Where an event tells that, the start is the one thing to
  # change and the rest goes with it.
  defp caused({key, event, _timeout_ms}, found, steps) do
    case culprit(found, steps) do
      nil ->
        {[], if(Enum.any?(steps, &answer?/1), do: found, else: either(found, event))}

      {why, id} ->
        told = Events.told_after(event)
        step = Enum.find(steps, &(&1["id"] == id))
        {[start_row(key, why, step["name"] || id, told)], beside(found, told)}
    end
  end

  # Before a step says what the person wants, both ways are offered: to check it, or to start later.
  defp either(found, event) do
    case Events.told_after(event) do
      nil ->
        found

      told ->
        Enum.map(found, fn
          %{rule: "answer_durable"} = durable -> Map.put(durable, :once, told.once)
          other -> other
        end)
    end
  end

  defp culprit(found, steps) do
    waits = Enum.find(found, &(&1.rule == "answer_waits"))
    changes = Enum.find(found, &(&1.rule == "answer_changes"))

    cond do
      waits != nil -> {:waits, waits.step}
      changes != nil and not Enum.any?(steps, &answer?/1) -> {:changes, changes.step}
      true -> nil
    end
  end

  defp answer?(step), do: step["type"] == Plugins.key(StepType.Answer)

  defp beside(found, nil), do: Enum.reject(found, &(&1.rule == "answer_durable"))
  defp beside(_found, _told), do: []

  defp start_row(key, why, step, told) do
    {message, detail, else_do} = start_words(why, step)

    %{
      rule: "answer_start",
      level: :error,
      group: gettext("Answer the caller"),
      node: key,
      message: message,
      detail: detail,
      suggestion:
        if(told,
          do:
            gettext(
              "Start once it is done instead: the workflow then runs in the background and may take as long as it needs."
            ),
          else: else_do
        ),
      fixes: after_fix(told[:once])
    }
  end

  defp start_words(:waits, step),
    do:
      {gettext("This start leaves no time to wait"),
       gettext(
         ~s(It checks something while it is being done and answers at once, but "{$step}" waits, and whoever saves or publishes would wait with it.),
         step: step
       ),
       gettext(
         "No event tells when this is done, so take the step that waits out, or put it in a workflow with another start."
       )}

  defp start_words(:changes, step),
    do:
      {gettext("This start is only for checking"),
       gettext(
         ~s(It checks something while it is being done and answers yes or no, but nothing here answers, and "{$step}" does more than read.),
         step: step
       ),
       gettext(
         "No event tells when this is done, so take that step out, or put it in a workflow with another start."
       )}

  defp answered_already([], _site_id, _workflow, _ctx), do: []
  defp answered_already(_starts, nil, _workflow, _ctx), do: []

  defp answered_already(_starts, _site_id, %{state: state}, _ctx)
       when state in [:paused, :archived],
       do: []

  defp answered_already(starts, site_id, _workflow, ctx) do
    triggers = Answering.triggers(site_id, ctx[:id])

    for {key, event, _timeout_ms} <- starts,
        found <- Answering.twice([event], triggers, ctx[:id], ctx[:actor]),
        do: Map.put(found, :trigger, key)
  end

  defp answering_row(found, memory) do
    %{
      rule: found.rule,
      level: found.level,
      group: gettext("Answer the caller"),
      message: answering_words(found.rule),
      detail: found.message,
      suggestion: answering_advice(found.rule, memory),
      fixes: after_fix(found[:once]) ++ answering_fixes(found.rule, memory)
    }
    |> memory_target(found)
  end

  defp after_fix(nil), do: []
  defp after_fix(once), do: [%{fix: "after", label: once}]

  # How it runs is the workflow's own, never its draft's, so the fix is a window, which asks first.
  # `memory` is whether the site has memory runs, and whether a step of the draft waits, which a run
  # in memory never can.
  defp answering_fixes("answer_durable", {true, false}),
    do: [%{fix: "memory", label: gettext("Run it in memory")}]

  defp answering_fixes(_rule, _memory), do: []

  defp answering_advice("answer_durable", {_on?, true}),
    do:
      gettext(
        "Another step of this workflow waits, which a run in memory cannot: put this start and what answers it in a workflow of its own."
      )

  defp answering_advice("answer_durable", {true, false}),
    do:
      gettext(
        "A run in memory goes through at once: it writes nothing down and never waits for a person."
      )

  defp answering_advice("answer_durable", {false, false}),
    do:
      gettext(
        "Runs in memory, which go through at once and write nothing down, are off for this site: a master turns them on first, in Automation's Settings, Memory runs."
      )

  defp answering_advice("answer_twice", _memory),
    do:
      gettext(
        "An action waits for one workflow, so this one cannot be published while the other answers."
      )

  defp answering_advice(_line, _memory),
    do:
      gettext(
        "The action waits for this workflow, so everything up to its answer only reads, and is quick."
      )

  defp answering_words("answer_twice"), do: gettext("Another workflow answers this event")
  defp answering_words("answer_durable"), do: gettext("A durable workflow cannot answer")
  defp answering_words("answer_time"), do: gettext("The action would wait too long")
  defp answering_words("answer_waits"), do: gettext("Waits while an action waits for it")

  defp answering_words("answer_changes"),
    do: gettext("Changes something before the action is done")

  defp answering_words("answer_web"), do: gettext("May take longer than the action waits")
  defp answering_words("answer_none"), do: gettext("May end with no answer")
  defp answering_words("answer_says"), do: gettext("Does not say what the event asks")
  defp answering_words("answer_slow"), do: gettext("A model may be too slow to answer")

  defp memory_off(site_id) do
    case MishkaAutomation.Memory.on?(site_id) do
      true ->
        []

      false ->
        [
          %{
            rule: "memory_off",
            level: :error,
            group: run_mode_group(),
            message: gettext("Memory runs are off for this site"),
            detail:
              gettext(
                "A run in memory goes through at once, writes nothing down and is lost if the server stops, so a master turns memory runs on for a site."
              ),
            suggestion:
              gettext(
                "Ask a master to turn memory runs on for this site, or switch this workflow to durable on its Settings tab."
              ) <> " " <> durable_words(),
            fixes: []
          }
        ]
    end
  end

  # The site's step plugins (Settings, "Step pipeline") are called by the durable walker around
  # each step; a memory run calls none of them (#142, owner's answer of 2026-12-11).
  defp memory_pipeline(site_id) do
    case MishkaAutomation.Settings.Pipeline.plugged?(site_id) do
      false ->
        []

      true ->
        [
          %{
            rule: "memory_pipeline",
            level: :warning,
            group: run_mode_group(),
            message: gettext("The site's step plugins do not run in memory"),
            detail:
              gettext(
                "This site has plugins that run before or after each step (Settings, Step pipeline). A memory run calls none of them."
              ),
            suggestion:
              gettext(
                "If this workflow needs them, switch it to durable on its Settings tab; else nothing to do."
              ) <> " " <> durable_words(),
            fixes: []
          }
        ]
    end
  end

  defp memory_row(found) do
    {message, suggestion} = memory_words(found.rule)

    %{
      rule: found.rule,
      level: :error,
      group: run_mode_group(),
      message: message,
      detail: found.message <> " " <> in_memory_words(),
      suggestion: suggestion <> " " <> durable_words(),
      fixes: []
    }
    |> memory_target(found)
  end

  # What the two ways to run mean, wherever a row names them.
  defp in_memory_words,
    do: gettext("In memory, a run goes through at once and nothing of it is written down.")

  defp durable_words,
    do: gettext("Durable, every step is written down, and a run may wait for days.")

  defp memory_target(row, %{step: step}) when is_binary(step), do: Map.put(row, :node, step)

  defp memory_target(row, %{trigger: trigger}) when is_binary(trigger),
    do: Map.put(row, :node, trigger)

  defp memory_target(row, %{group: group}) when is_binary(group),
    do: Map.put(row, :container, group)

  defp memory_target(row, _found), do: row

  defp memory_words("memory_waits"),
    do:
      {gettext("Waits, which a memory run cannot"),
       gettext("Switch this workflow to durable on its Settings tab, or take the wait out.")}

  defp memory_words("memory_asks"),
    do:
      {gettext("A person would be asked before it"),
       gettext("Raise the workflow's level, or switch it to durable on its Settings tab.")}

  defp memory_words("memory_step_type"),
    do:
      {gettext("This step does not run in memory"),
       gettext("Use a step that runs in memory, or switch this workflow to durable.")}

  defp memory_words("memory_group"),
    do:
      {gettext("This group does not run in memory"),
       gettext("Run its steps one after another, or switch this workflow to durable.")}

  defp memory_words("memory_trigger"),
    do:
      {gettext("This start does not run in memory"),
       gettext("Start it from a webhook, a CMS event or by hand, or switch it to durable.")}

  defp memory_words("memory_loop"),
    do:
      {gettext("This loop goes round too often for memory"),
       gettext("Lower the loop's cap, or switch this workflow to durable.")}

  defp memory_words("memory_script"),
    do:
      {gettext("This script cannot run in memory"),
       gettext("Read only input() and settings(), or switch this workflow to durable.")}

  defp memory_words("memory_retry"),
    do:
      {gettext("This step waits too long between tries"),
       gettext("Shorten its pause between tries, or switch this workflow to durable.")}

  defp memory_words("memory_number"),
    do:
      {gettext("A memory run has no number"),
       gettext("Take run.number out of this step, or switch this workflow to durable.")}

  # Lua (#94): a script step that cannot run on this site, or runs with limits it did not choose,
  # and a group whose Done when is empty or cannot be read; in either, each call it may not make. An empty
  # code is `step_setting`'s already, and code that does not parse is named by the run.
  ## A step no run may take

  # What the site never allows is in memory (`MishkaAutomation.Hub.Rules.Kept.never/1`).
  defp never_allowed(_draft, nil), do: []

  defp never_allowed(draft, site_id) do
    rules =
      case Kept.never(site_id) do
        {:ok, rules} -> rules
        {:error, _unread} -> []
      end

    for step <- List.wrap(draft["steps"]),
        rule = Enum.find(rules, &BlockRule.blocks_step?(&1.pattern, step)),
        do: never_finding(step, rule)
  end

  defp never_finding(step, rule) do
    tool = Use.tool_of(step)
    named? = BlockRule.blocks?(rule.pattern, tool)

    %{
      rule: "never_allowed",
      level: :warning,
      holds: named?,
      group: steps_group(),
      node: step["id"],
      message:
        if(named?,
          do: gettext("This site never allows the tool {$tool}", tool: tool),
          else: gettext("This site never allows this kind of step")
        ),
      detail:
        gettext(
          "The rule {$rule} under Never allowed, at any level, stops the run here, and no approval changes it. Its reason: {$why}",
          rule: rule.pattern,
          why: rule.why
        ),
      suggestion:
        gettext("Take the step out, or lift the rule under Autonomy levels, Never allowed."),
      fixes: []
    }
  end

  # A step whose own address every run would refuse, as the publish does.
  defp inside_address(draft, workflow) do
    for %{id: id, message: message} <- Inside.steps(draft) do
      %{
        rule: "inside_address",
        level: :error,
        holds: true,
        group: steps_group(),
        node: id,
        field: "url",
        message: message,
        detail: gettext("Every real run would fail at this step.") <> " " <> held_back(workflow),
        suggestion: gettext("Write an address that can be reached from outside this network."),
        fixes: []
      }
    end
  end

  # A step whose connection was never made, was removed or renamed, or came with a draft from another
  # site. It holds a publish and is no error, since an error would stop the try, which needs none.
  defp no_connection(draft, site_id, workflow) do
    for %{id: id, message: message} <- Missing.steps(draft, site_id) do
      %{
        rule: "no_connection",
        level: :warning,
        holds: true,
        group: steps_group(),
        node: id,
        message: message,
        detail:
          gettext(
            "A try in the sandbox works without it. Every real run would fail at this step."
          ) <>
            " " <> held_back(workflow),
        suggestion:
          gettext(
            "Add a connection with this name, or pick another one of this site in the step's Setup."
          ),
        fixes: [%{fix: "connect", label: gettext("Connect it")}]
      }
    end
  end

  # A step whose type the site turned off: what is live runs on, and no new version holds it.
  defp type_off(draft, site_id, workflow) do
    for %{id: id, type: type} <- StepTypesOn.off(draft, site_id) do
      {message, suggestion} = StepTypesOn.said(type, site_id)

      %{
        rule: "type_off",
        level: :warning,
        holds: true,
        group: steps_group(),
        node: id,
        message: message,
        detail:
          gettext("A new version takes no step of a type that is off.") <>
            " " <> held_back(workflow),
        suggestion: suggestion,
        fixes: []
      }
    end
  end

  # Whoever edits the workflow may take a pack off a step: it is seen here before it is live.
  defp security_checks(draft, %{site_id: site_id} = workflow) do
    for %{step: id, pack: pack, checks: checks} <-
          PackRule.lost(live_definition(workflow), draft, site_id) do
      %{
        rule: "security_checks",
        level: :warning,
        group: steps_group(),
        node: id,
        message: gettext("This step no longer runs the security checks of {$pack}", pack: pack),
        detail:
          gettext(
            "The live version runs them here: {$checks}. Once this is published, none does.",
            checks: Enum.join(checks, ", ")
          ),
        suggestion:
          gettext(
            "Pick the pack again under the step's checks, in the profile it had, or publish it as it is."
          ),
        fixes: []
      }
    end
  end

  defp security_checks(_draft, _not_saved_yet), do: []

  # What its examples hold, as the publish of this very draft would be told: they stop it, or did not
  # check it yet. What is decided there is decided in the publish window. Nothing is asked once a model
  # that failed Safety holds it, as the publish itself asks nothing then.
  defp examples(document, to_do, ctx, %{site_id: site_id} = workflow) do
    with false <- Enum.any?(to_do, &(&1.rule == "model_unsafe")),
         saved = Document.saved_draft(document),
         true <- Publish.asks?(saved),
         {:ok, definition} <-
           Draft.definition(saved, site_id, step_retries: workflow.step_retries),
         look = Publish.by_examples(workflow, definition, live_definition(workflow)),
         "" <> why <- Publish.refusal(look, %{}, ctx[:actor]) do
      [
        %{
          rule: "examples",
          level: :warning,
          holds: true,
          group: publish_group(),
          message: PublishCheck.title(look),
          detail: why,
          suggestion:
            gettext(
              "Press Publish: its window tries them, shows what they said, and lets you decide."
            ),
          fixes: []
        }
      ]
    else
      _nothing_holds -> []
    end
  end

  defp examples(_document, _to_do, _ctx, _not_saved_yet), do: []

  defp live_definition(%{live_version: %{definition: definition}}), do: definition
  defp live_definition(_never_published), do: nil

  # A step that runs a workflow that starts nothing: a run waits there, and a start before it.
  defp called_stopped(_draft, nil, _id, _workflow), do: []

  defp called_stopped(draft, site_id, id, workflow) do
    for found <- Called.steps(draft, site_id, id) do
      %{
        rule: "called_stopped",
        level: :warning,
        holds: found.holds?,
        group: steps_group(),
        node: found.id,
        message: found.message,
        detail: called_detail(found.holds?, workflow),
        suggestion: found.suggestion,
        fixes: []
      }
    end
  end

  defp called_detail(true, workflow),
    do:
      gettext("No run gets past this step as the site stands now.") <>
        " " <> held_back(workflow)

  defp called_detail(false, _workflow),
    do: gettext("It may be published. Every run waits at this step.")

  # A step whose machine takes no work of this project, or none now: a run waits there, or does without it.
  defp machine_off(draft, site_id, workflow) do
    for found <- Named.steps(draft, site_id, workflow && workflow.project_id) do
      %{
        rule: "machine_off",
        level: :warning,
        holds: found.holds?,
        group: steps_group(),
        node: found.id,
        message: found.message,
        detail:
          if(found.holds?, do: found.detail <> " " <> held_back(workflow), else: found.detail),
        suggestion: found.suggestion,
        fixes: []
      }
    end
  end

  # A step that starts this workflow again: meant so behind a condition, else the site's limit ends it.
  defp called_circle(_draft, nil, _id), do: []

  defp called_circle(draft, site_id, id) do
    for found <- Circle.steps(draft, site_id, id) do
      %{
        rule: "called_circle",
        level: :warning,
        group: steps_group(),
        node: found.id,
        message: circle_said(found.straight?),
        detail:
          gettext(
            "Each run starts the next one. After {$limit} in a chain the step fails, so without a condition that ends it no run finishes well.",
            limit: Origin.limit(site_id)
          ),
        suggestion:
          gettext(
            "Put the step behind an If that ends it, or pick another workflow in its Setup."
          ),
        fixes: []
      }
    end
  end

  defp circle_said(true), do: gettext("It runs this workflow itself")
  defp circle_said(false), do: gettext("The workflow it runs leads back to this one")

  # What a finding that holds the publish means for the workflow: a version that is live stays so.
  defp held_back(%{live_version_id: "" <> _id}),
    do:
      gettext(
        "The version that is live stays live, and a new one is not published until this is solved."
      )

  defp held_back(_never_published),
    do: gettext("The workflow is not published until this is solved.")

  # A tool step whose tool no run may use here, or the person the workflow runs as may not: the
  # person and their rights are read once.
  defp tool_rights(_draft, _document, nil, _ctx, _workflow), do: []

  defp tool_rights(draft, document, site_id, ctx, workflow) do
    case Stopped.calls(draft) do
      [] ->
        []

      steps ->
        calls = for {step, tool} <- steps, do: {step["id"], tool}

        owner =
          ctx[:id]
          |> Rights.runs_as(site_id, ctx[:actor])
          |> AccessPermissions.with_permissions()

        tool_stopped(steps, site_id, owner, workflow) ++
          tool_values(steps, places(document), site_id, owner) ++ no_right(calls, site_id, owner)
    end
  end

  defp tool_values(steps, at, site_id, owner) do
    for {step, name} <- steps,
        found <- [
          name |> Tools.of(site_id) |> ToolCall.by_input(site_id, owner, step["settings"]["args"])
        ],
        not is_nil(found) do
      found
      |> value_finding(name)
      |> Map.merge(%{rule: "tool_values", group: steps_group(), node: step["id"], fixes: []})
      |> focus(%{"step" => step["id"], "field" => "args"}, at)
    end
  end

  defp value_finding({:now, %{cap: :ask} = rule}, tool),
    do: %{
      level: :note,
      message: gettext("Its tool asks a person first with these values"),
      detail:
        gettext("A rule on {$tool} asks before each such call, at every level: {$values}.",
          tool: tool,
          values: values_said(rule)
        ),
      suggestion: who_answers()
    }

  defp value_finding({:may, %{cap: :ask} = rule, names}, tool),
    do: %{
      level: :note,
      message: gettext("Its tool may ask a person first"),
      detail:
        gettext(
          "The run gives the value of {$inputs}. A rule on {$tool} asks first, at every level: {$values}.",
          inputs: Enum.join(names, ", "),
          tool: tool,
          values: values_said(rule)
        ),
      suggestion: who_answers()
    }

  defp value_finding({:record, %{cap: :ask} = rule}, tool),
    do: %{
      level: :note,
      message: gettext("Its tool may ask a person first"),
      detail:
        gettext(
          "A rule on {$tool} looks at the record the step changes too, and asks first, at every level: {$values}.",
          tool: tool,
          values: values_said(Rule.about(rule))
        ),
      suggestion: who_answers()
    }

  defp value_finding({:record, rule}, tool),
    do: %{
      level: :warning,
      message: gettext("A rule may stop its tool"),
      detail:
        gettext(
          "A rule on {$tool} looks at the record the step changes too, and the run fails at this step when it stops it: {$values}.",
          tool: tool,
          values: values_said(Rule.about(rule))
        ),
      suggestion: gettext("Hand the tool another record, or take the step out.")
    }

  defp value_finding({:now, rule}, tool),
    do: %{
      level: :warning,
      holds: true,
      message: gettext("A rule stops its tool with these values"),
      detail:
        gettext("Every run fails at this step. The rule on {$tool}: {$values}.",
          tool: tool,
          values: values_said(rule)
        ),
      suggestion: gettext("Hand the tool another value, or take the step out.")
    }

  defp value_finding({:may, rule, names}, tool),
    do: %{
      level: :warning,
      message: gettext("A rule may stop its tool"),
      detail:
        gettext(
          "The run gives the value of {$inputs}, and fails at this step when a rule on {$tool} stops it: {$values}.",
          inputs: Enum.join(names, ", "),
          tool: tool,
          values: values_said(rule)
        ),
      suggestion: gettext("Hand the tool another value, or take the step out.")
    }

  defp who_answers,
    do:
      gettext(
        "Say in the step's Setup who answers its card. With nobody there, the person the run acts as does."
      )

  defp values_said(%{when: wanted}), do: values_said(wanted)

  defp values_said(wanted),
    do:
      Enum.map_join(wanted, "; ", fn {name, values} ->
        gettext("{$input} is {$values}", input: name, values: Enum.join(values, ", "))
      end)

  # What a rule of Never allowed stops is `never_allowed`'s, and one about its values `tool_values`'.
  defp tool_stopped(calls, site_id, owner, workflow) do
    for %{by: :tool} = found <- Stopped.steps(calls, site_id, owner) do
      %{
        rule: "tool_stopped",
        level: :warning,
        holds: true,
        group: steps_group(),
        node: found.id,
        message: found.message,
        detail:
          gettext("Every run fails at this step as the site stands now.") <>
            " " <> held_back(workflow),
        suggestion: found.suggestion,
        fixes: []
      }
    end
  end

  defp no_right(calls, site_id, owner) do
    gaps = calls |> Enum.map(&elem(&1, 1)) |> Rights.gaps(owner, site_id)

    for {id, tool} <- calls, {gap, sentence} <- List.wrap(gaps[tool]) do
      %{
        rule: "no_right",
        level: :warning,
        group: steps_group(),
        node: id,
        message: sentence,
        detail:
          gettext(
            "A schedule, an event or a webhook runs it as the workflow's owner. A run that will surely come to this step does not start; one that may take another way fails here. A run another person starts has that person's rights."
          ),
        suggestion: gap_closed(gap),
        fixes: []
      }
    end
  end

  defp gap_closed(:right),
    do: gettext("Give the owner the right to use the tool, or take the step out.")

  defp gap_closed(:sign_in),
    do:
      gettext(
        "Its owner opens the server's page in the MCP hub and presses Sign in. Or take the step out."
      )

  # A record holds some values no other may have. One written with nothing of the run in it works once.
  defp same_again(draft, document, site_id) do
    for step <- List.wrap(draft["steps"]),
        tool = Use.tool_of(step),
        %{resource: resource, action: action} when resource != nil <- [Tools.of(tool, site_id)],
        name = same_words(step, resource, action) do
      focus(
        %{
          rule: "same_again",
          level: :warning,
          group: steps_group(),
          node: step["id"],
          message: gettext("Every run would make it with the same {$input}", input: name),
          detail:
            gettext(
              "No two records may have the same {$input}, so the second run is refused here.",
              input: name
            ),
          suggestion:
            gettext("Put something of the run in it, such as its number: {$value}.",
              value: "#{handed(step, name)}-{{run.number}}"
            ),
          fixes: []
        },
        %{"step" => step["id"], "field" => "args"},
        places(document)
      )
    end
  end

  defp same_words(step, resource, action) do
    case Info.action(resource, action) do
      %{type: :create} ->
        resource
        |> Info.identities()
        |> Enum.map(&Enum.map(&1.keys -- [:site_id], fn key -> to_string(key) end))
        |> Enum.find_value(fn keys ->
          keys != [] and Enum.all?(keys, &fixed?(handed(step, &1))) and hd(keys)
        end)

      _other ->
        nil
    end
  end

  defp fixed?(value) when is_binary(value),
    do: String.trim(value) != "" and not String.contains?(value, "{{")

  defp fixed?(_value), do: false

  defp handed(step, name) do
    case get_in(step, ["settings", "args"]) do
      %{"input" => %{} = input} = args -> args[name] || input[name]
      %{} = args -> args[name]
      _none -> nil
    end
  end

  defp scripts(draft, ctx) do
    script = Plugins.key(MishkaAutomation.StepType.Script)
    steps = for step <- List.wrap(draft["steps"]), step["type"] == script, do: step

    groups =
      for group <- List.wrap(draft["groups"]),
          get_in(group, ["rules", "join"]) == Plugins.key(MishkaAutomation.JoinRule.Script),
          do: group

    site_id = if steps == [], do: nil, else: Document.site_of(ctx)
    site = if steps == [], do: nil, else: MishkaAutomation.Script.limits(site_id, nil, nil)
    on? = steps == [] or MishkaAutomation.Script.enabled?(site_id)

    callable =
      if steps == [], do: [], else: MishkaAutomation.Script.Help.callable(:script, site_id)

    Enum.flat_map(
      steps,
      &(script_step(&1, on?, site) ++ step_calls(&1, callable) ++ step_keys(&1))
    ) ++
      Enum.flat_map(groups, &script_group(&1, ctx))
  end

  defp step_calls(%{"settings" => %{"code" => code}} = step, callable)
       when is_binary(code) and code != "" do
    case MishkaAutomation.Script.refused_calls(code, callable) do
      {:ok, refused} -> Enum.map(refused, &step_call(&1, step))
      :error -> []
    end
  end

  defp step_calls(_step, _callable), do: []

  defp step_keys(%{"settings" => %{"code" => code}} = step) when is_binary(code) do
    for line <- MishkaAutomation.Script.typed_keys(code) do
      %{
        rule: "script",
        level: :warning,
        group: steps_group(),
        node: step["id"],
        field: "code",
        message: gettext("Holds what looks like a key on line {$line}", line: line),
        detail:
          gettext(
            "The code is kept in every version, and each run shows it under \"What it received\", so whoever reads a run could read the key."
          ),
        suggestion:
          gettext(
            "Keep the key in a connection, call the service from a step that uses it, and take it out of the code."
          ),
        fixes: []
      }
    end
  end

  defp step_keys(_step), do: []

  defp step_call(call, step) do
    call
    |> refused_call()
    |> Map.merge(%{
      group: steps_group(),
      node: step["id"],
      field: "code",
      detail: step_call_detail(call),
      suggestion: step_call_suggestion(call)
    })
  end

  defp refused_call(%{call: call, line: line}) when is_integer(line),
    do: %{
      rule: "script",
      level: :warning,
      message:
        gettext("Calls {$call} on line {$line}, which is not allowed", call: call, line: line),
      fixes: []
    }

  defp refused_call(%{call: call}),
    do: %{
      rule: "script",
      level: :warning,
      message: gettext("Calls {$call}, which is not allowed", call: call),
      fixes: []
    }

  defp step_call_detail(%{kind: :sandbox}),
    do: gettext("The sandbox refuses this call, so the step fails when it gets there.")

  defp step_call_detail(%{kind: :action}),
    do: gettext("A script calls only the actions listed under its code, so a run fails here.")

  defp step_call_suggestion(%{kind: :sandbox}),
    do:
      gettext(
        "Take the call out: read the run with input() and the step's settings with settings()."
      )

  defp step_call_suggestion(%{kind: :action}),
    do: gettext("Call one of the actions listed under the code, or take the call out.")

  defp script_step(step, on?, site) do
    settings = step["settings"] || %{}
    asked_ms = settings["time_limit_ms"]
    asked_mb = settings["memory_mb"]

    [
      {not on?, gettext("Lua is off on this site"),
       gettext("This site turned Lua scripts off, so this step fails every time it runs."),
       gettext("Turn \"Run Lua scripts\" on in Settings, or remove the step.")},
      {on? and is_nil(asked_ms) and is_nil(asked_mb), gettext("No limits of its own"),
       gettext("It runs with the site's limits: {$time} ms and {$mb} MB.",
         time: site.ms,
         mb: site.mb
       ), gettext("Set a time and a memory limit that fit what the script does.")},
      {on? and (above?(asked_ms, site.ms) or above?(asked_mb, site.mb)),
       gettext("Asks for more than the site allows"),
       gettext(
         "It asks for more time or memory than this site allows, so it runs with {$time} ms and {$mb} MB.",
         time: site.ms,
         mb: site.mb
       ), gettext("Lower its limits, or raise the site's in Settings.")}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(fn {true, message, detail, suggestion} ->
      %{
        rule: "script",
        level: :warning,
        group: steps_group(),
        node: step["id"],
        message: message,
        detail: detail,
        suggestion: suggestion,
        fixes: []
      }
    end)
  end

  defp above?(asked, most), do: is_integer(asked) and asked > most

  defp script_group(group, ctx) do
    options = get_in(group, ["rules", "join_options"]) || %{}
    expression = options["expression"]
    language = options["language"]

    case MishkaAutomation.JoinRule.Script.check(expression, language) do
      :ok ->
        group_calls(group, expression, language) ++
          where_it_runs(language, ctx, %{container: group["key"], field: "join_expression"})

      {:error, sentence} ->
        [
          %{
            rule: "script",
            level: :error,
            group: groups_group(),
            container: group["key"],
            message: done_when_unread(expression),
            detail: sentence,
            suggestion: gettext("Write one expression over the counts, like ok >= 2."),
            fixes: []
          }
        ]
    end
  end

  defp done_when_unread(expression) when expression in [nil, ""],
    do: gettext("Its Done when is empty")

  defp done_when_unread(_expression), do: gettext("Its Done when cannot be read")

  defp lua?(language), do: ScriptLanguages.key(language) == ScriptLanguages.default()

  # Where an expression in a language other than Lua runs (#128): a note on its place, and an
  # error when its language is not on for this site, which refuses the save as well.
  defp where_it_runs(language, ctx, place) do
    case {lua?(language), ScriptLanguages.fetch(language)} do
      {false, {:ok, module}} -> language_findings(module, ctx, place)
      _lua_or_unknown -> []
    end
  end

  defp language_findings(module, ctx, place) do
    label = module.info().label
    site_id = Document.site_of(ctx)

    runs = %{
      rule: "script",
      level: :note,
      group: groups_group(),
      message: gettext("Runs as {$language}", language: label),
      detail: isolation_words(MishkaAutomation.Plugins.values(module).isolation),
      suggestion: gettext("Nothing to do: this says where the code runs."),
      fixes: []
    }

    off = %{
      rule: "script",
      level: :error,
      group: groups_group(),
      message: gettext("{$language} is not on for this site", language: label),
      detail:
        gettext("A master turns {$language} on for a site; until then it cannot be saved here.",
          language: label
        ),
      suggestion:
        gettext("Write it in Lua, or ask a master to turn {$language} on.", language: label),
      fixes: []
    }

    [runs | if(ScriptLanguages.on?(module, site_id), do: [], else: [off])]
    |> Enum.map(&Map.merge(&1, place))
  end

  defp isolation_words(:in_vm),
    do:
      gettext(
        "In the CMS's own VM, through an interpreter that runs only what its language allows, with a step limit."
      )

  defp isolation_words(:worker_node),
    do: gettext("On a worker node of its own, with nothing of the CMS to reach.")

  defp isolation_words(:os_process), do: gettext("In a process of the system, outside the VM.")

  defp group_calls(group, expression, language) do
    {:ok, refused} = MishkaAutomation.JoinRule.Script.refused_calls(expression, language)

    findings =
      Enum.map(refused, &refused_call/1) ++
        Enum.map(unknown_names(expression, :expression, language), &done_when_unknown/1)

    for finding <- findings do
      Map.merge(finding, %{
        group: groups_group(),
        container: group["key"],
        field: "join_expression",
        detail:
          gettext(
            "A Done when expression reads only the counts: total, needed, ok, refused, failed and open."
          ),
        suggestion: gettext("Write one expression over the counts, like ok >= 2.")
      })
    end
  end

  # The names an expression of `place` (`:expression`, a Done when; `:loop`, a loop while an
  # expression) reads that its place does not hand it, nor its language
  # (`ScriptLanguages.unknown_names/3`).
  defp unknown_names(expression, place, language) do
    known = Enum.map(MishkaAutomation.Script.Help.entries(place, nil), & &1.name)

    case ScriptLanguages.unknown_names(language, expression, known) do
      {:ok, unknown} -> unknown
      :error -> []
    end
  end

  defp done_when_unknown(%{name: name}),
    do: %{
      rule: "script",
      level: :warning,
      message:
        gettext(
          "Reads {$name}, which a Done when does not have; it is nil when the group checks it.",
          name: name
        ),
      fixes: []
    }

  # A loop while an expression (`MishkaAutomation.PipeKind.ScriptLoop`) whose expression is empty
  # or not one expression, and each call in it its language refuses: on its pipe, the row press in
  # its field.
  defp script_loops(document, ctx) do
    for edge <- document.edges,
        %{"script" => script} = pipe <- [Document.pipe_of(edge)],
        is_binary(script),
        finding <- script_loop(Helpers.field(edge, :id), script, pipe["language"], ctx),
        do: finding
  end

  defp script_loop(edge, script, language, ctx) do
    case ScriptLanguages.check(language, script) do
      :ok ->
        {:ok, refused} = ScriptLanguages.refused_calls(language, script)

        Enum.map(refused, &loop_call(&1, edge)) ++
          Enum.map(unknown_names(script, :loop, language), &loop_unknown(&1, edge)) ++
          where_it_runs(language, ctx, %{edge: edge, field: "script"})

      {:error, unfit} ->
        [
          %{
            rule: "script",
            level: :error,
            group: groups_group(),
            edge: edge,
            field: "script",
            message: loop_unread(unfit),
            detail: loop_unfit(unfit, language),
            suggestion: loop_suggestion(),
            fixes: []
          }
        ]
    end
  end

  defp loop_unread(:empty), do: gettext("Its loop is empty")
  defp loop_unread(_unfit), do: gettext("Its loop cannot be read")

  defp loop_call(call, edge) do
    call
    |> refused_call()
    |> Map.merge(%{
      group: groups_group(),
      edge: edge,
      field: "script",
      detail:
        gettext(
          "A loop reads only round and the run's input, steps, trigger and run; a call the sandbox refuses fails the run there."
        ),
      suggestion: loop_suggestion()
    })
  end

  defp loop_unknown(%{name: name}, edge),
    do: %{
      rule: "script",
      level: :warning,
      group: groups_group(),
      edge: edge,
      field: "script",
      message:
        gettext(
          "Reads {$name}, which a loop does not have; it is nil when the run reaches it.",
          name: name
        ),
      detail:
        gettext(
          "A loop reads round, the run's input, steps, trigger and run, and its language's own names."
        ),
      suggestion: loop_suggestion(),
      fixes: []
    }

  defp loop_unfit(:empty, _language), do: gettext("The loop has no expression yet.")

  defp loop_unfit(:too_long, language) do
    case lua?(language) do
      true ->
        gettext(
          "A Lua loop's expression is at most {$count} characters, with no Lua comment (--).",
          count: ScriptLanguages.longest(language)
        )

      false ->
        gettext("A loop's expression is at most {$count} characters.",
          count: ScriptLanguages.longest(language)
        )
    end
  end

  defp loop_unfit(:unreadable, language),
    do:
      gettext("The loop's expression is not one {$language} expression.",
        language: ScriptLanguages.label(language)
      )

  defp loop_unfit(:unknown_language, language),
    do: gettext("No script language {$language} is installed.", language: language)

  defp loop_suggestion,
    do: gettext("Write one expression over round and the run's data, like round < 3.")

  # A top-level group no pipe leaves, in a workflow of more than one group: a run ends there. An
  # empty or otherwise flagged group is already a finding of its own.
  defp ways_out(document, found, filled) do
    tops = Enum.filter(document.containers, &(Helpers.field(&1, :parent) in [nil, ""]))
    flagged = MapSet.new(found, & &1[:container])
    leaving = MapSet.new(document.edges, &Helpers.field(&1, :from))

    for container <- tops,
        match?([_, _ | _], tops),
        id = Helpers.field(container, :id),
        not MapSet.member?(leaving, id),
        not MapSet.member?(flagged, id),
        not empty?(document, id, filled) do
      %{
        rule: "no_way_out",
        level: :note,
        group: groups_group(),
        container: id,
        message: gettext("A run ends here"),
        detail: gettext("No pipe leaves this group, so the run is done once it is."),
        suggestion: gettext("Draw a pipe out of it if the run should go on."),
        fixes: []
      }
    end
  end

  defp workflow(%{id: id, actor: actor}) when is_binary(id) do
    case Publishing.workflow(id, actor, [:tried_in_sandbox, :live_version]) do
      {:ok, workflow} -> workflow
      _unread -> nil
    end
  end

  defp workflow(_not_saved_yet), do: nil

  # What the workflow asks of whoever starts it, read against its own person.
  defp starter_permission(%{starter_permission: "" <> _name} = workflow) do
    with {:ok, person} <- Fire.runs_as(workflow),
         "" <> sentence <- StarterPermission.refusal(workflow, person, :runs_as) do
      [
        %{
          rule: "starter_permission",
          level: :warning,
          group: publish_group(),
          message: sentence,
          detail:
            gettext(
              "A schedule, an event or a webhook starts it as the workflow's owner, so none of them starts it."
            ),
          suggestion:
            gettext(
              "Give the owner the permission, or change \"Who starts it also needs\" in the workflow's Settings."
            ),
          fixes: []
        }
      ]
    else
      _held_or_nobody -> []
    end
  end

  defp starter_permission(_asks_for_none), do: []

  # What only a publish waits for is nobody's to do while the draft is the live version: it comes with the
  # first change.
  defp before_publish(document, draft, to_do, ctx, workflow) do
    case same_as_live?(workflow, document) do
      true ->
        []

      false ->
        type_off(draft, Document.site_of(ctx), workflow) ++
          security_checks(draft, workflow) ++
          examples(document, to_do, ctx, workflow) ++ sandbox(workflow, draft)
    end
  end

  defp same_as_live?(%{live_version: %{definition: %{}}} = workflow, document) do
    draft = document |> Document.saved_draft() |> SaveDraft.kept()
    not Publishing.changed?(%{workflow | draft: draft})
  end

  defp same_as_live?(_never_published, _document), do: false

  defp sandbox(%{tried_in_sandbox: false}, draft) do
    case MishkaAutomation.Workflow.ToDo.sandbox_first?(draft) do
      true -> [untried()]
      false -> []
    end
  end

  defp sandbox(_tried_or_unread, _draft), do: []

  # A warning, not an error: it does not stop the stage's button (the Preview it asks for refuses
  # the same errors), but `MishkaAutomation.Builder.Publishing.publish/3` waits for it, so the bar
  # never reads "Ready" and the Audit never "Ready to publish" while it is due.
  defp untried,
    do: %{
      rule: "sandbox",
      level: :warning,
      holds: true,
      group: publish_group(),
      message: gettext("Never tried in the sandbox"),
      detail:
        gettext(
          "A publish waits for one run in the sandbox, where outside actions are only written down unless a step is set to run for real."
        ),
      suggestion: gettext("Try it in the sandbox from the top bar."),
      fixes: [%{fix: "try", label: gettext("Try it now")}]
    }

  # The four rows the Publish rail showed (#33), as passed rows or as notes that point below: a
  # passed row says what holds, a note what does not yet.
  defp checklist(found) do
    [
      {"ready_steps", gettext("Every step has what it needs"),
       gettext("Some steps still need something"),
       gettext("Settings, connections and inputs are set."),
       &(Publishing.holds?(&1) and &1.group in [steps_group(), people_group()])},
      {"ready_groups", gettext("Every group has a way in and a way out"),
       gettext("Some groups have no way in or out yet"),
       gettext("Every group has steps and a pipe that leads into it."),
       &(&1.rule in ~w(start_alone empty_group) or
           (&1.level == :error and &1.rule in ~w(unreached pipe_rule pipe_kind group pipe draft)))},
      {"ready_loops", gettext("Every loop has a cap"), gettext("A loop has no cap yet"),
       gettext("No run goes round a loop forever."), &(&1.rule == "loop_cap")},
      {"ready_people", gettext("No outside action without a person"),
       gettext("An outside action runs with nobody asked"),
       gettext("Every step that reaches outside sits behind a person's answer."),
       &(&1.rule == "outside_unasked")}
    ]
    |> Enum.map(fn {rule, holds, held_back, passed, holds?} ->
      checked(
        %{rule: rule, group: publish_group(), fixes: []},
        {holds, held_back, passed},
        found |> Enum.filter(holds?) |> Enum.split_with(&(&1.rule == "model_unsafe"))
      )
    end)
  end

  defp checked(row, {holds, _held_back, passed}, {[], []}),
    do: Map.merge(row, %{level: :ok, message: holds, detail: passed})

  # A model that failed Safety is named here with where another is picked: nothing is missing in the step.
  defp checked(row, _words, {[_one | _more] = unsafe, []}),
    do:
      Map.merge(row, %{
        level: :note,
        message: gettext("The model of a step did not pass Safety"),
        detail: ways(unsafe)
      })

  defp checked(row, {_holds, held_back, _passed}, {unsafe, others}) do
    below =
      gettext(
        ".input {$count :number}\n.match $count\none {{One finding below holds it back.}}\n* {{{$count} findings below hold it back.}}",
        count: length(others)
      )

    detail = Enum.reject([below, ways(unsafe)], &(&1 == "")) |> Enum.join(" ")
    Map.merge(row, %{level: :note, message: held_back, detail: detail})
  end

  defp ways(unsafe),
    do: unsafe |> Enum.map(&"#{&1.detail} #{&1.suggestion}") |> Enum.uniq() |> Enum.join(" ")

  @doc """
  Runs the fix `fix` of the finding kind `rule` on `targets` (`fix/5` of
  `MishkaCmsCore.Builder.Kind.Document`): the ops that clear it, as one History row, for every
  target whose finding still stands and still offers that fix; a sentence when none does, or when
  the fix is not one this Audit offers. "Try it now" opens the Preview window, "Run it in memory" the
  one that sets how the workflow runs, and "Connect it" the one that makes the connection.
  """
  @spec fix(String.t(), String.t(), [MishkaCmsCore.Builder.Kind.Document.target()], map(), map()) ::
          {:ops, [map()], String.t()} | {:window, module()} | {:error, String.t()}
  def fix("sandbox", "try", _targets, _document, _ctx),
    do: {:window, MishkaAutomationWeb.Builder.Preview.Window}

  def fix(rule, fix, targets, document, ctx) do
    standing =
      document
      |> findings(ctx)
      |> Enum.filter(&(&1.rule == rule and target(&1) in targets and offers?(&1, fix)))

    case standing do
      [] -> {:error, gettext("This is fixed already.")}
      found -> fixed(rule, fix, found, document, ctx)
    end
  end

  defp offers?(found, fix), do: Enum.any?(found[:fixes] || [], &(&1.fix == fix))

  defp fixed("empty_group", "remove", found, document, _ctx) do
    ops =
      found
      |> Enum.flat_map(&[&1.container | Document.inner_groups(document, &1.container)])
      |> Enum.uniq()
      |> Enum.sort_by(&depth(document, &1), :desc)
      |> Enum.map(&%{kind: :remove_container, id: &1})

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: removed an empty group}}\n* {{Fixed: removed {$count} empty groups}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("answers", "me", found, _document, %{actor: %{id: id}}) when is_binary(id) do
    ops =
      Enum.map(
        found,
        &%{
          kind: :set_data,
          id: &1.node,
          path: ["settings", "answered_by"],
          value: ["user:" <> id]
        }
      )

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: you answer its cards}}\n* {{Fixed: you answer the cards of {$count} steps}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("repeat_unsafe", "once", found, _document, _ctx) do
    ops =
      Enum.map(
        found,
        &%{kind: :set_data, id: &1.node, path: ["retry", "max_attempts"], value: 1}
      )

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: a step is tried once}}\n* {{Fixed: {$count} steps are tried once}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("answers", "me", _found, _document, _ctx),
    do: {:error, gettext("Sign in again to be named the answerer.")}

  defp fixed("step_setting", "default", found, document, _ctx) do
    at = places(document)

    ops =
      found
      |> Enum.flat_map(&defaults_of(at, &1.node))
      |> Enum.uniq()
      |> Enum.map(fn {node, key, default} ->
        %{kind: :set_data, id: node, path: ["settings", key], value: default}
      end)

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: filled a default}}\n* {{Fixed: filled {$count} defaults}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("question_form", "add_field", found, document, _ctx) do
    at = places(document)

    ops =
      Enum.map(found, fn finding ->
        form = Map.put(form_of(at, finding.node), "fields", [answer_field()])
        %{kind: :set_data, id: finding.node, path: ["settings", "form"], value: form}
      end)

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: added an answer field}}\n* {{Fixed: added {$count} answer fields}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("step_type", "remove", found, _document, _ctx) do
    ops = Enum.map(found, &%{kind: :remove_node, id: &1.node})

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: removed a step}}\n* {{Fixed: removed {$count} steps}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("loop_cap", "cap", found, document, ctx) do
    cap = loop_cap()
    ops = Enum.flat_map(found, &loop_ops(document, &1.edge, %{"max_visits" => cap}, ctx))

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: capped a loop at {$n}}}\n* {{Fixed: capped {$count} loops at {$n}}}",
        n: cap,
        count: length(found)
      )

    {:ops, ops, label}
  end

  defp fixed(rule, "always", found, document, ctx) when rule in ["pipe_rule", "pipe_kind"] do
    at = places(document)
    ops = Enum.flat_map(found, &always_ops(document, at.edges[&1.edge], ctx))

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: made a pipe always}}\n* {{Fixed: made {$count} pipes always}}",
        count: length(found)
      )

    {:ops, ops, label}
  end

  defp fixed("unreached", "connect", found, document, ctx) do
    found
    |> Enum.map(&outermost(document, &1.container))
    |> Enum.uniq()
    |> Enum.reduce_while([], fn group, ops ->
      case connect_op(document, group, ctx) do
        {:ok, op} -> {:cont, [op | ops]}
        {:error, sentence} -> {:halt, sentence}
      end
    end)
    |> connected()
  end

  defp fixed("no_path", "ends", found, document, _ctx) do
    had = Map.new(document.nodes, &{Helpers.field(&1, :id), ends_on(&1)})

    ops =
      for %{node: id, ends: ends} <- found,
          do: %{kind: :set_data, id: id, path: ["ends_on"], value: Enum.uniq(had[id] ++ ends)}

    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: a run may end at a step}}\n* {{Fixed: a run may end at {$count} steps}}",
        count: length(ops)
      )

    {:ops, ops, label}
  end

  defp fixed("start_alone", "join", _found, document, ctx) do
    %{start: start} = alone = document |> Document.to_draft() |> Draft.alone()

    case plain_pipe(start, led_to(alone), document, ctx) do
      {:ok, op} -> {:ops, [op], gettext("Fixed: joined the start")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp fixed(rule, "after", found, document, _ctx)
       when rule in ["answer_start", "answer_durable"] do
    alone? = match?([_only], TriggerPart.ordered(document.nodes))

    ops =
      Enum.flat_map(found, fn %{node: id} ->
        node = Enum.find(document.nodes, &(Helpers.field(&1, :id) == id))
        settings = TriggerPart.of_node(node)["settings"]
        %{event: told} = Events.told_after(settings["event"])
        moved = moved_fields(settings["event"], told)

        [
          %{
            kind: :set_data,
            id: id,
            path: ["trigger", "settings"],
            value: after_settings(settings, told.key, moved)
          }
          | if(alone?, do: read_moved(document, moved), else: [])
        ]
      end)

    {:ops, ops, gettext("Fixed: starts once it is done")}
  end

  defp fixed("no_connection", "connect", [%{node: step} | _same], _document, %{actor: actor}) do
    case ConnectWindow.may?(actor) do
      true ->
        ConnectWindow.start_with(step)
        {:window, ConnectWindow}

      false ->
        {:error,
         gettext(
           "Only a person who may change this site's settings can add a connection. Ask one."
         )}
    end
  end

  defp fixed("answer_durable", "memory", _found, _document, _ctx),
    do: {:window, MishkaAutomationWeb.Builder.FormWindow.RunInMemory}

  defp fixed(_rule, _fix, _found, _document, _ctx),
    do: {:error, gettext("This fix is not offered here.")}

  # The names of the event `asked` that `told` hands under another: `title` is `post.title` there.
  defp moved_fields(asked, told) do
    for field <- Events.field_paths(asked) -- told.fields,
        to = Enum.find(told.fields, &String.ends_with?(&1, "." <> field)),
        [first | _inner] = String.split(field, "."),
        into: %{},
        do: {first, String.replace_suffix(to, field, first)}
  end

  # What only a start that answers has goes; its "Only when" reads the fields where they are now.
  defp after_settings(settings, event, moved) do
    settings
    |> Map.drop(~w(delivery timeout_ms fallback refusal))
    |> Map.put("event", event)
    |> Map.replace_lazy("only_when", &OnlyWhen.moved(&1, moved))
  end

  # The ops that make every part of the draft read each moved field where it is now.
  defp read_moved(_document, moved) when moved == %{}, do: []

  defp read_moved(document, moved) do
    parts = Enum.reject(document.nodes, &TriggerPart.trigger?/1)

    for part <- parts ++ document.containers ++ document.edges,
        {key, value} <- plain(Helpers.field(part, :data) || %{}),
        now = reads_moved(value, moved),
        now != value,
        do: %{kind: :set_data, id: Helpers.field(part, :id), path: [key], value: now}
  end

  defp reads_moved(%{} = map, moved) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, reads_moved(value, moved)} end)

  defp reads_moved(list, moved) when is_list(list), do: Enum.map(list, &reads_moved(&1, moved))

  defp reads_moved(text, moved) when is_binary(text) do
    Regex.replace(~r/(?<![\w.])input\.([\w-]+)/u, text, fn _whole, field ->
      "input." <> Map.get(moved, field, field)
    end)
  end

  defp reads_moved(other, _moved), do: other

  defp connected(sentence) when is_binary(sentence), do: {:error, sentence}

  defp connected(ops) do
    label =
      gettext(
        ".input {$count :number}\n.match $count\none {{Fixed: connected a group}}\n* {{Fixed: connected {$count} groups}}",
        count: length(ops)
      )

    {:ops, Enum.reverse(ops), label}
  end

  defp connect_op(document, group, ctx) do
    case before(document, group) do
      nil -> {:error, drawn_by_hand()}
      from -> plain_pipe(from, group, document, ctx)
    end
  end

  defp ends_on(node),
    do: node |> Helpers.field(:data) |> Value.string_keys() |> Map.get("ends_on") |> List.wrap()

  defp plain_pipe(from, to, document, ctx) do
    case Document.new_edge(from, to, document, ctx) do
      {:ok, item} ->
        {:ok,
         %{
           kind: :add_edge,
           item: Map.put(item, "data", %{"kind" => Plugins.key(Always)})
         }}

      {:error, sentence} ->
        {:error, sentence}

      _loop ->
        {:error, drawn_by_hand()}
    end
  end

  defp drawn_by_hand,
    do: gettext("Draw this pipe on the canvas: it goes back to an earlier group.")

  # Any pipe becomes an `always` one through the pipe kinds (`Document.convert/5`); a loop, which
  # stays a loop with its cap, only loses the half-written rule.
  defp always_ops(document, %{} = edge, ctx) do
    id = Helpers.field(edge, :id)

    case Document.convert(document, id, Plugins.key(Always), %{}, fix_extra(ctx)) do
      {:ops, ops, _words} ->
        ops

      {:error, _loop} ->
        loop_ops(document, id, %{}, ctx)
    end
  end

  defp always_ops(_document, _gone, _ctx), do: []

  # A pipe made a pipe back through the pipe kinds (`Document.convert/5`): its own kind when that
  # is a kind for a pipe back (an extension's "While" stays one), else the first such kind (the
  # loop), so its cap, its kind, its tone and the words on its badge change together; a cap the
  # kind refuses is set as it is.
  defp loop_ops(document, id, params, ctx),
    do: loop_ops(back_kind(Document.pipe_of(document, id)), document, id, params, ctx)

  defp loop_ops(nil, _document, id, params, _ctx),
    do: [%{kind: :set_edge, id: id, item: %{"max_visits" => params["max_visits"] || loop_cap()}}]

  defp loop_ops(kind, document, id, params, ctx) do
    case Document.convert(document, id, Plugins.key(kind), params, fix_extra(ctx)) do
      {:ops, ops, _words} ->
        ops

      {:error, _refused} ->
        [
          %{
            kind: :set_edge,
            id: id,
            item: %{
              "max_visits" => params["max_visits"] || loop_cap(),
              "tone" => Plugins.values(kind).tone
            }
          },
          %{kind: :set_data, id: id, path: ["condition"], value: nil},
          %{kind: :set_data, id: id, path: ["kind"], value: Plugins.key(kind)}
        ]
    end
  end

  defp back_kind(pipe) do
    kinds = Enum.filter(Plugins.all(:pipe_kinds), &PipeKind.back?/1)
    Enum.find(kinds, List.first(kinds), &(Plugins.key(&1) == (pipe || %{})["kind"]))
  end

  defp fix_extra(ctx), do: %{actor: ctx[:actor], workflow_id: ctx[:id]}

  @doc """
  The field "Add an answer field" puts in a question's empty form: one required line of text,
  `answer`, which later steps read as `steps.<id>.output.answer`.
  """
  @spec answer_field() :: map()
  def answer_field,
    do: %{"name" => "answer", "label" => gettext("Answer"), "type" => "text", "required" => true}

  defp loop_cap, do: Defaults.loop_runs()

  defp defaults_of(at, node) do
    settings =
      get_in(Value.string_keys(Helpers.field(at.nodes[node], :data) || %{}), ["settings"]) || %{}

    for {key, default} <- type_defaults(node_type(at, node)),
        settings[key] in [nil, ""],
        do: {node, key, default}
  end

  defp setting_default(type, key), do: type |> type_defaults() |> Map.get(key)

  defp type_defaults(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      settings.__struct__()
      |> Map.from_struct()
      |> Map.reject(fn {_key, value} -> is_nil(value) or is_struct(value) end)
      |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
    else
      _none -> %{}
    end
  end

  defp form_fields(at, node), do: form_of(at, node)["fields"] || []

  defp form_of(at, node) do
    data = (at.nodes[node] && Helpers.field(at.nodes[node], :data)) || %{}

    case get_in(Value.string_keys(data), ["settings", "form"]) do
      %{} = form -> Value.string_keys(form)
      _none -> %{}
    end
  end

  defp node_type(at, id), do: at.nodes[id] && Helpers.field(at.nodes[id], :type)
  defp node_group(at, id), do: at.nodes[id] && Helpers.field(at.nodes[id], :container)

  # The groups a start begins in: each trigger's, or the first group when there is none.
  @doc """
  The keys of the groups of `document` a run starts in: each trigger's group, or the first group
  when it holds no trigger yet. Such a group is never removed for being empty.
  """
  @spec start_groups(map()) :: MapSet.t(String.t())
  def start_groups(document) do
    case Enum.filter(document.nodes, &trigger?/1) do
      [] -> document.containers |> Enum.take(1) |> MapSet.new(&Helpers.field(&1, :id))
      triggers -> MapSet.new(triggers, &Helpers.field(&1, :container))
    end
  end

  # The top-level group drawn just before `group`, which a run would come from.
  defp before(document, group) do
    document.containers
    |> Enum.filter(&(Helpers.field(&1, :parent) in [nil, ""]))
    |> Enum.map(&Helpers.field(&1, :id))
    |> Enum.take_while(&(&1 != group))
    |> List.last()
  end

  defp trigger?(node), do: node |> plain() |> TriggerPart.trigger?()

  defp info(type, key) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Map.get(Plugins.values(module), key)
      :error -> nil
    end
  end

  defp target(%{node: id}) when is_binary(id), do: {:node, id}
  defp target(%{container: id}) when is_binary(id), do: {:container, id}
  defp target(%{edge: id}) when is_binary(id), do: {:edge, id}
  defp target(_found), do: nil

  # The paths out of each group, by outcome: two lines with one name, condition lines with no
  # Otherwise line (a run that fits none ends there), and a line in a colour of its own so close
  # to the loop's amber that it may read as a loop. Warnings, never a stop.
  defp paths(document) do
    names = Map.new(document.containers, &{Helpers.field(&1, :id), Helpers.field(&1, :label)})

    paths =
      document.edges
      |> Enum.reject(&(Document.meet?(&1) or looped?(&1)))
      |> Enum.group_by(&{Helpers.field(&1, :from), Helpers.field(&1, :on)})

    Enum.flat_map(paths, fn {{from, _on}, edges} ->
      same_names(edges, names[from]) ++ no_otherwise(edges, names[from])
    end) ++ amber(Enum.concat(Map.values(paths)))
  end

  defp looped?(edge),
    do:
      is_integer(Helpers.field(edge, :max_visits)) or
        (stored(edge)["kind"] || "always") in ["loop", "script_loop"]

  defp same_names(edges, group) do
    edges
    |> Enum.filter(&(is_binary(stored(&1)["name"]) and stored(&1)["name"] != ""))
    |> Enum.group_by(&String.downcase(stored(&1)["name"]))
    |> Enum.flat_map(fn
      {_name, [_first, second | _rest]} ->
        [
          %{
            rule: "paths",
            level: :warning,
            group: groups_group(),
            edge: Helpers.field(second, :id),
            message:
              gettext("Two lines out of {$group} are both named {$name}.",
                group: group,
                name: stored(second)["name"]
              ),
            detail: gettext("A run tells them apart, a person reading the canvas may not."),
            suggestion: gettext("Give one of them another name."),
            fixes: []
          }
        ]

      _one ->
        []
    end)
  end

  defp no_otherwise(edges, group) do
    kinds = Enum.map(edges, &(stored(&1)["kind"] || "always"))

    case "condition" in kinds and "always" not in kinds and
           Enum.all?(kinds, &(&1 in ["condition", "always"])) do
      true ->
        [
          %{
            rule: "paths",
            level: :note,
            group: groups_group(),
            edge: edges |> Enum.find(&(stored(&1)["kind"] == "condition")) |> Helpers.field(:id),
            message:
              gettext("When none of the conditions out of {$group} holds, the run ends there.",
                group: group
              ),
            detail: gettext("Lines are tried in order; the first that holds is taken."),
            suggestion: gettext("Add an Otherwise line if it should go on."),
            fixes: []
          }
        ]

      false ->
        []
    end
  end

  defp amber(edges) do
    for edge <- edges, PipeColour.near_loop?(to_string(Helpers.field(edge, :tone))) do
      %{
        rule: "paths",
        level: :warning,
        group: groups_group(),
        edge: Helpers.field(edge, :id),
        message: gettext("This line's colour is close to the loop's amber"),
        detail: gettext("Amber marks a loop on the canvas, so the line may read as one."),
        suggestion: gettext("Pick another colour, unless it is what you want."),
        fixes: []
      }
    end
  end

  defp stored(edge), do: Shapes.to_data(Helpers.field(edge, :data) || %{})

  defp steps_group, do: gettext("Steps")
  defp people_group, do: gettext("People")
  defp groups_group, do: gettext("Groups and pipes")
  defp publish_group, do: gettext("Before you publish")
  defp run_mode_group, do: gettext("Run mode")

  defp plain(%_{} = struct), do: struct |> Map.from_struct() |> Value.string_keys()
  defp plain(map), do: Value.string_keys(map)
end
