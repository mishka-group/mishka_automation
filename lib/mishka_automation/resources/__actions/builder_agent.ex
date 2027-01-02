# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.BuilderAgent do
  @moduledoc """
  The body of `MishkaAutomation.Builder.Agent`'s six actions, one `:step` each: `:read`, `:apply`,
  `:undo`, `:check` (the action `:read_problems`), `:draft` and `:try`, the sandbox
  (`MishkaAutomation.Builder.Trial`). Each other runs `MishkaCmsBuilder.AgentKindDocument`'s action of the
  same name on the workflow kind as the caller, with the call's context, so the builder's policy
  (the kind's permission and the switch), its session, its Presence and its History are the ones
  a person's change goes through.

  `:apply` and `:draft` read the draft as the builder holds it first (one `:read_kind`), so each op
  is made on the document the change lands on; the ops are checked again inside the change by the
  kind's `check/3`, so a change someone made in between is never written over unseen. A group an op
  adds gets its place on the canvas after them (`MishkaAutomation.Builder.Room`). `:read`
  adds the workflow's `draft_revision` as `stamp` (one read of one column). A document is answered with
  each step's icon and line as the canvas draws them now (`MishkaAutomationWeb.Builder.Nodes.face/1`).

  ## The whole it leaves

  Before an `:apply` lands, the draft all its ops leave together is judged
  (`MishkaAutomation.Builder.Whole`, #446), for every agent: what has one right answer is mended, in the
  same undo step, and told under `mended`; what has none refuses the call. `left` says what the person
  should hear of a draft that is right as it is.

  ## The site's assistant

  A call that comes from a run started for an answer of the assistant
  (`MishkaAutomation.AssistantMessage`, #323) goes through the page of the person who asked
  (`MishkaAutomation.Builder.Door`), so it needs no agents turned on: only while that answer is
  `working`, only for the document it is about, and only to read, change and check it. Any other
  call of such a run is refused. Each change that lands is written on the answer in words
  (`MishkaAutomation.Builder.Changed`), one update, and so is what its one try did. After a try it
  changes nothing in that answer: a fix is the person's to say yes to first. A call of any other run
  costs one read more, by the run.

  An answer to a person who asked to have a changed answer read
  (`MishkaAutomation.Builder.AnswerFix`) changes only how that answer is read: a call that does more is
  refused whole, with what it was kept on the answer for the person to say yes to. Its try replays the
  run that asked, whatever input the model sends.

  ## What its filters find

  An answer of `:apply` that touched a filter says under `finds` how many of the site's records it
  keeps now (`MishkaAutomation.Builder.Finds`), and the assistant's answer says it to the person.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Builder.{AgentOp, AnswerFix, Changed, Door, Finds, Publishing}
  alias MishkaAutomation.Builder.{Refused, RenameWorkflow, Room, Trial, Whole}
  alias MishkaAutomation.Hub.Error
  alias MishkaAutomation.People
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.{Code, Document, Helpers, Nodes, WorkflowKind}
  alias MishkaCmsBuilder.AgentKindDocument
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op

  # The most refusals one answer tells.
  @refusals 8

  @page_gone gettext_noop(
               "The page this was asked on was closed or loaded again, so nothing more can be changed from here. Open the workflow and ask again."
             )

  @other_tab gettext_noop(
               "This page was loaded again, or you opened the workflow in another tab, and the page you asked on edits it no more. So nothing was changed. It is no question of rights: ask again on the page that edits it."
             )

  @other_person gettext_noop(
                  "{$name} edits this workflow now, so nothing was changed from here. It is no question of rights: ask them to finish or to hand it over, then ask again."
                )

  @somebody gettext_noop(
              "Someone else edits this workflow now, so nothing was changed from here. It is no question of rights: ask them to finish or to hand it over, then ask again."
            )

  @impl true
  def run(input, opts, context) do
    call = %{
      actor: context.actor,
      tenant: context.tenant,
      context: Map.take(input.context || %{}, [:shared]),
      answer: nil
    }

    with {:ok, call} <- through(call, opts[:step], input.arguments.id) do
      step(opts[:step], input.arguments, call)
    end
  end

  # The answer the calling run was started for, when it was for one.
  defp through(call, step, id) do
    case answer(call) do
      nil ->
        {:ok, call}

      %{state: :working, document_id: ^id} = answer ->
        case step not in [:read, :check] and is_map(answer.trial) do
          true -> invalid(:id, tried_already())
          false -> {:ok, %{call | answer: answer}}
        end

      _over_or_another ->
        invalid(
          :id,
          plain(
            "default",
            gettext_noop(
              "The assistant may change only the workflow it was asked about, and only while it answers."
            ),
            []
          )
        )
    end
  end

  defp tried_already,
    do:
      plain(
        "default",
        gettext_noop(
          "You tried the draft in this answer already. Say what each step did, and when one failed ask the person whether you may make your fix."
        ),
        []
      )

  defp answer(%{context: %{shared: %{automation_origin: %{run_id: run_id}}}} = call)
       when is_binary(run_id) do
    case call.actor.site_id || call.tenant do
      nil -> nil
      site_id -> AssistantMessage.of_run(run_id, site_id)
    end
  end

  defp answer(_call), do: nil

  # An answer that could not even read the draft (its page was loaded again) did nothing for the
  # person, who reads why and may ask it again.
  defp step(:read, %{id: id}, call) do
    case builder(:read_kind, %{id: id}, call) do
      {:ok, read} ->
        answer =
          read
          |> as_drawn()
          |> Map.merge(%{ops: AgentOp.ops(), stamp: stamp(id, call)})
          |> Map.delete(:kind)

        {:ok, answer}

      {:error, refused} ->
        if match?(%{changed: [], tried: []}, call.answer), do: tried(call.answer, nil, refused)
        {:error, refused}
    end
  end

  defp step(:apply, %{label: label} = args, call) do
    case applied_as(args, call) do
      {:apart, changes} ->
        if !args.dry_run, do: set_apart(call.answer, changes)
        invalid(:ops, further(changes))

      {:error, refused} ->
        if call.answer, do: tried(call.answer, label, refused)
        {:error, refused}

      landed ->
        landed
    end
  end

  defp step(:undo, %{change_id: nil}, %{answer: nil}) do
    invalid(
      :change_id,
      plain("default", gettext_noop("is required: the change_id workflows.apply answered."), [])
    )
  end

  defp step(:undo, %{id: id, change_id: change_id}, %{answer: nil} = call),
    do: builder(:undo, %{id: id, step_id: change_id}, call)

  # For the person the assistant takes back what its last answer changed, as their own Restore does.
  defp step(:undo, %{id: id}, %{answer: answer} = call) do
    with {:ok, before} <- to_take_back(answer),
         {:ok, undone} <- taken_back(Enum.reverse(before.step_ids), id, call) do
      said =
        plain("default", gettext_noop("Took back: {$changes}"),
          changes: Enum.join(before.changed, " ")
        )

      landed(answer, [said], [%{}], nil)
      AssistantMessage.stands([before.id], answer.site_id, true)
      {:ok, undone |> Map.delete(:undone) |> Map.put(:took_back, before.changed)}
    end
  end

  defp step(:rename, %{id: id} = args, call) do
    with {:ok, _read} <- builder(:read_kind, %{id: id}, call),
         {:ok, workflow} <- Publishing.workflow(id, call.actor),
         {:ok, wanted} <- other_words(args, workflow),
         {:ok, renamed} <- called(wanted, call) do
      if call.answer do
        {lines, parts} = workflow |> called_words(wanted) |> Enum.unzip()
        landed(call.answer, lines, parts, nil)
      end

      {:ok, %{name: renamed.name, description: renamed.description}}
    else
      {:error, sentence} when is_binary(sentence) -> invalid(:id, sentence)
      {:error, error} -> {:error, error}
    end
  end

  defp step(:check, %{id: id}, call), do: builder(:check, %{id: id}, call)

  defp step(:try, %{id: id, input: input}, call) do
    with {:ok, workflow} <- Publishing.workflow(id, call.actor),
         started = started_with(call.answer, workflow, input),
         {:ok, trial} <- Trial.run(workflow, started, call.actor, call.context) do
      if call.answer, do: told(call.answer, trial)
      {:ok, trial}
    else
      {:error, sentence} when is_binary(sentence) -> invalid(:id, sentence)
      {:error, error} -> {:error, error}
    end
  end

  defp step(:draft, %{id: id, draft: draft, stamp: stamp}, call) do
    with {:ok, read} <- builder(:read_kind, %{id: id}, call),
         :ok <- current(id, stamp, call),
         {:ok, graph} <- Graph.builder(read.document),
         {:ok, whole} <- draft |> own_run_limit(graph) |> coded(graph, ctx(id, call)),
         {:ok, landed} <-
           builder(
             :apply_ops,
             %{
               id: id,
               label: plain("default", gettext_noop("Kept a new draft"), []),
               ops: [%{"kind" => "replace", "graph" => whole}]
             },
             call
           ) do
      {:ok, left_out(landed, draft, whole)}
    end
  end

  defp to_take_back(%{changed: [_one | _more]}) do
    invalid(
      :id,
      plain(
        "default",
        gettext_noop(
          "You changed something in this answer already, so change it again instead of taking it back."
        ),
        []
      )
    )
  end

  defp to_take_back(answer) do
    case AssistantMessage.last_change(answer) do
      nil ->
        invalid(
          :id,
          plain("default", gettext_noop("There is no change of yours left to take back."), [])
        )

      before ->
        {:ok, before}
    end
  end

  # The newest of its undo steps first: each is the last one the builder has by then.
  defp taken_back(step_ids, id, call) do
    Enum.reduce_while(step_ids, nil, fn step_id, _before ->
      case builder(:undo, %{id: id, step_id: step_id}, call) do
        {:ok, undone} -> {:cont, {:ok, undone}}
        refused -> {:halt, refused}
      end
    end)
  end

  # What the workflow is called and does now, with what the call says instead.
  defp other_words(args, workflow) do
    now = %{
      workflow_id: workflow.id,
      name: workflow.name,
      description: get_in(workflow.draft, ["meta", "description"])
    }

    case Map.merge(
           now,
           args |> Map.take([:name, :description]) |> Map.reject(&is_nil(elem(&1, 1)))
         ) do
      ^now ->
        invalid(
          :name,
          plain(
            "default",
            gettext_noop("The workflow is called so already: this changes nothing."),
            []
          )
        )

      wanted ->
        {:ok, wanted}
    end
  end

  defp called(wanted, call) do
    RenameWorkflow
    |> Ash.Changeset.for_create(:rename, wanted, actor: call.actor, tenant: call.tenant)
    |> Ash.create()
  end

  defp called_words(was, %{name: name, description: description}) do
    called =
      if name != was.name do
        said =
          plain("default", gettext_noop(~s(The workflow "{$was}" is called "{$name}" now.)),
            was: was.name,
            name: name
          )

        {said, %{"called" => name}}
      end

    does =
      if description != get_in(was.draft, ["meta", "description"]) do
        {plain("default", gettext_noop(~s(What it does says now: "{$words}".)),
           words: description
         ), %{}}
      end

    Enum.reject([called, does], &is_nil/1)
  end

  # How long a run may take is the workflow's own setting, which its Settings tab changes without
  # moving the stamp: a whole draft carries the one the agent read, if any, so the one held now stays.
  defp own_run_limit(draft, graph) do
    draft = Shapes.to_data(draft)
    held = Document.to_draft(graph)["limits"]["max_run_seconds"]

    case draft["limits"] || %{} do
      %{} = limits -> Map.put(draft, "limits", Map.put(limits, "max_run_seconds", held))
      _wrong_kind -> draft
    end
  end

  # The agent reads what of its draft was not taken over, as a person does in the Code view.
  defp left_out(landed, draft, whole) do
    case draft |> Shapes.to_data() |> Code.left_out(Document.to_draft(whole)) do
      [] -> landed
      sentences -> Map.put(landed, :left_out, sentences)
    end
  end

  # Its steps with the lines the canvas draws now, not those they were made with.
  defp as_drawn(%{document: %{nodes: nodes} = document} = answer) do
    people = Document.answerers(document)
    put_in(answer.document.nodes, Enum.map(nodes, &Nodes.face(&1, people)))
  end

  defp as_drawn(answer), do: answer

  # What the filters this change touched find on the site now, read as the caller.
  defp finds(made, call) do
    site_id = if call.answer, do: call.answer.site_id, else: call.actor.site_id || call.tenant

    steps =
      for node <- List.last(made).after.nodes,
          %{} = data <- [node |> Helpers.field(:data) |> Shapes.to_data()],
          do: %{
            "id" => Helpers.field(node, :id),
            "type" => Helpers.field(node, :type),
            "name" => Helpers.field(node, :label),
            "settings" => data["settings"] || %{}
          }

    changed =
      for one <- made, step = Changed.part(one.op, one.before, one.after)["step"], do: step

    Finds.of(steps, changed, %{actor: call.actor, site_id: site_id})
  end

  # What landed, in the canvas forms' words, on the answer whose run made it, then what its filters
  # find.
  defp noted(nil, _made, _finds, _landed), do: :ok

  defp noted(answer, made, finds, landed) do
    parts =
      Enum.map(made, &Changed.part(&1.op, &1.before, &1.after)) ++
        Enum.map(finds, &%{"step" => &1.step, "finds" => true})

    landed(
      answer,
      Enum.map(made, &words/1) ++ Enum.map(finds, & &1.said),
      parts,
      landed[:step_id]
    )
  end

  defp landed(answer, changed, parts, step_id) do
    answer
    |> Ash.Changeset.for_update(
      :landed,
      %{changed: changed, parts: parts, step_id: step_id},
      tenant: answer.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp told(answer, trial) do
    answer
    |> Ash.Changeset.for_update(:try_out, %{trial: trial},
      tenant: answer.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp applied_as(%{id: id, ops: ops, label: label, dry_run: dry_run?}, call) do
    with {:ok, read} <- builder(:read_kind, %{id: id}, call),
         {:ok, graph} <- Graph.builder(read.document),
         {:ok, sent} <- translated(ops, graph, ctx(id, call)),
         :ok <- changing(sent),
         {:ok, mended, open} <- whole(sent, graph, ctx(id, call)),
         made = sent ++ mended,
         :ok <- only_reads(made, AnswerFix.of(call.answer)),
         graph_ops = Enum.flat_map(made, & &1.graph_ops) ++ Room.places(graph, left(made, graph)),
         {:ok, landed} <-
           builder(:apply_ops, %{id: id, label: label, ops: graph_ops, dry_run: dry_run?}, call) do
      finds = finds(made, call)
      if !dry_run?, do: noted(call.answer, made, finds, landed)

      {:ok,
       landed
       |> as_drawn()
       |> named_change()
       |> Map.merge(said(mended: Enum.map(mended, &words/1), left: open, finds: finds))}
    end
  end

  defp said(parts), do: parts |> Enum.reject(&match?({_key, []}, &1)) |> Map.new()

  # The ops that make the whole of them right, made as the agent's own are.
  defp whole(sent, graph, ctx) do
    later = left(sent, graph)

    with {:ok, %{ops: ops, left: open}} <- Whole.judge(graph, later),
         {:ok, mended} <- translated(ops, later, ctx) do
      {:ok, mended, open}
    else
      {:error, sentences} -> {:error, Enum.map(sentences, &refusal/1)}
    end
  end

  defp refusal("" <> sentence), do: :ops |> invalid(sentence) |> elem(1)
  defp refusal(refused), do: refused

  defp words(%{op: op, before: before, after: later}), do: Changed.words(op, before, later)

  # A fix of a changed answer reads it another way and does nothing else. What a real call wanted beyond
  # it is kept for the person; a dry run only asked.
  defp only_reads(_made, nil), do: :ok

  defp only_reads(made, %{"step" => step}) do
    made
    |> Enum.reject(
      &AnswerFix.Reads.only?(Document.to_draft(&1.before), Document.to_draft(&1.after), step)
    )
    |> Enum.map(&words/1)
    |> case do
      [] -> :ok
      changes -> {:apart, changes}
    end
  end

  defp set_apart(answer, changes) do
    answer
    |> Ash.Changeset.for_update(:set_apart, %{apart: changes},
      tenant: answer.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp further(changes),
    do:
      plain(
        "default",
        gettext_noop(
          "Nothing of this call was made: a fix changes only how the new answer is read, and this does more: {$changes} Send the rest without it. The person is shown it and says yes to it in a message of their own."
        ),
        changes: Enum.join(changes, " ")
      )

  defp started_with(answer, workflow, input) do
    fix = AnswerFix.of(answer)
    (fix && AnswerFix.replay(fix, workflow)) || %{input: input}
  end

  # The builder's undo step is a `change_id` to an agent: beside the ids of the workflow's steps, a
  # `step_id` reads as the step the agent has just added.
  defp named_change(%{step_id: id} = landed),
    do: landed |> Map.delete(:step_id) |> Map.put(:change_id, id)

  defp named_change(landed), do: landed

  # Ops that leave the draft as it was make no undo step, and the agent is told so.
  defp changing(made) do
    case Enum.all?(made, &(&1.graph_ops == [])) do
      true ->
        invalid(
          :ops,
          plain(
            "default",
            gettext_noop("The draft is like that already: this changes nothing."),
            []
          )
        )

      false ->
        :ok
    end
  end

  defp left([], graph), do: graph
  defp left(made, _graph), do: List.last(made).after

  # What the person reads when the assistant ends with nothing in the draft: the change it was to
  # make, and why each part of it was refused.
  defp tried(answer, label, refused) do
    why =
      refused
      |> List.wrap()
      |> Enum.flat_map(&(Map.get(&1, :errors) || [&1]))
      |> Enum.map(&(Map.get(&1, :message) || Map.get(&1, :sentence)))
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    answer
    |> Ash.Changeset.for_update(:refused, %{tried: Enum.reject([label | why], &is_nil/1)},
      tenant: answer.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp builder(action, args, %{answer: %{ask: ask}} = call) do
    args = Map.put(args, :kind, WorkflowKind.key())

    case Door.run(ask, action, args,
           actor: call.actor,
           tenant: call.tenant,
           context: call.context
         ) do
      {:error, sentence} when is_binary(sentence) ->
        {:error, not_here(sentence, args.id, call)}

      {:error, %Ash.Error.Forbidden{} = error} ->
        {:error, not_here(Error.own_words(error), args.id, call)}

      answer ->
        answer
    end
  end

  defp builder(action, args, call) do
    AgentKindDocument
    |> Ash.ActionInput.for_action(action, Map.put(args, :kind, WorkflowKind.key()),
      actor: call.actor,
      tenant: call.tenant,
      context: call.context
    )
    |> Ash.run_action()
    |> with_why(args.id, call)
  end

  # The ask ended with the page that made it: the person or somebody else has the draft open in
  # another page now, or closed or loaded that one again. The builder's own sentence, when it has
  # another reason. The person reads it too, and asks again where they can.
  defp not_here(sentence, id, %{actor: %{id: me} = person}) do
    case sentence in [nil, Door.over()] and {:gone, Door.held_by(id)} do
      false -> Refused.exception(sentence: sentence)
      {:gone, nil} -> Refused.exception(sentence: plain("default", @page_gone, []))
      {:gone, ^me} -> Refused.exception(sentence: plain("default", @other_tab, []))
      {:gone, holder} -> Refused.exception(sentence: other_person(holder, person))
    end
  end

  defp other_person(holder, person) do
    case People.by_id([holder], person) do
      %{^holder => %{name: name}} -> plain("default", @other_person, name: name)
      _unknown -> plain("default", @somebody, [])
    end
  end

  # The builder's refusal in its own words (agents are off for the document, `Refused`), for a
  # workflow the caller may read: any other id is one that is not there, whoever has it.
  defp with_why({:error, %Ash.Error.Forbidden{} = error}, id, call) do
    case {Error.own_words(error), stamp(id, call)} do
      {nil, _any} -> {:error, error}
      {_why, nil} -> not_there(id)
      {why, _stamp} -> {:error, Refused.exception(sentence: why)}
    end
  end

  defp with_why(answer, _id, _call), do: answer

  defp not_there(id),
    do: {:error, Ash.Error.Query.NotFound.exception(resource: Workflow, primary_key: id)}

  defp ctx(id, call),
    do: %{actor: call.actor, site_id: call.actor.site_id || call.tenant, id: id}

  # EACH OP ON THE GRAPH THE ONES BEFORE IT LEFT, so a later op names a step an earlier one added:
  # the agent's op made into the builder's ops (`AgentOp.graph_ops/3`), then those ops applied to
  # a copy. Every refusal is told at once, each with the op's place and field, since an agent that
  # hears one at a time spends a turn on each. An op on a part a refused one would have made says
  # nothing of its own, so it is left out.
  defp translated(ops, graph, ctx) do
    ops
    |> Stream.with_index()
    |> Enum.reduce(%{graph: graph, made: [], refused: [], lost: []}, &told(&1, &2, ctx))
    |> case do
      %{refused: [], made: made} -> {:ok, Enum.reverse(made)}
      %{refused: refused} -> {:error, refused |> Enum.reverse() |> Enum.take(@refusals)}
    end
  end

  defp told({raw, at}, acc, ctx) do
    with false <- Enum.any?(named(raw), &(&1 in acc.lost)),
         {:ok, next, one} <- one(raw, acc.graph, ctx) do
      %{acc | graph: next, made: [one | acc.made]}
    else
      true ->
        %{acc | lost: [own(raw) | acc.lost]}

      {:error, {field, sentence}} ->
        {:error, refusal} = invalid("ops.#{at}.#{field}", sentence)
        %{acc | refused: [refusal | acc.refused], lost: [own(raw) | acc.lost]}
    end
  end

  # The parts an op names, and the one it makes.
  defp named(%{} = raw) do
    setup = given(raw, :setup)

    for(key <- [:step, :group, :after, :from, :to, :pipe, :start], do: given(raw, key))
    |> Kernel.++([if(is_map(setup), do: given(setup, :parent))])
    |> Kernel.++(raw |> given(:parts) |> List.wrap())
    |> Enum.reject(&is_nil/1)
  end

  defp named(_no_op), do: []

  defp own(%{} = raw), do: given(raw, :id)
  defp own(_no_op), do: nil

  defp given(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp one(raw, graph, ctx) do
    with {:ok, op} <- built(raw),
         {:ok, graph_ops} <- AgentOp.graph_ops(op, graph, ctx),
         {:ok, next} <- landed(graph_ops, graph) do
      {:ok, next, %{op: op, before: graph, after: next, graph_ops: graph_ops}}
    end
  end

  defp built(raw) do
    case AgentOp.builder(raw) do
      {:ok, op} ->
        {:ok, op}

      {:error, errors} ->
        {:error, not_built(raw, errors)}
    end
  end

  defp not_built(%{} = raw, errors) do
    op = given(raw, :op)

    case {AgentOp.op?(op), errors} do
      {false, _errors} ->
        {:op, AgentOp.offered_ops()}

      {true, [%{action: :authorized_fields, field: key} | _rest]} when key != :op ->
        {key, AgentOp.not_taken(op, to_string(key))}

      {true, [%{} = error | _rest]} ->
        {error[:field] || :op, to_string(error[:message])}

      {true, _errors} ->
        {:op, not_valid()}
    end
  end

  defp not_built(_no_map, _errors), do: {:op, not_valid()}

  defp not_valid, do: plain("default", gettext_noop("This op is not valid."), [])

  defp landed(graph_ops, graph) do
    Enum.reduce_while(graph_ops, {:ok, graph}, fn params, {:ok, acc} ->
      with {:ok, op} <- Op.build(params),
           {:ok, next} <- applied(Op.apply_to(op, acc)) do
        {:cont, {:ok, next}}
      else
        {:error, sentence} when is_binary(sentence) ->
          {:halt, {:error, {:op, sentence}}}

        _refused ->
          {:halt, {:error, {:op, not_valid()}}}
      end
    end)
  end

  defp applied({:ok, graph}), do: {:ok, graph}
  defp applied({:ok, graph, _focus}), do: {:ok, graph}
  defp applied(refused), do: refused

  # A WHOLE DRAFT, read as the Code view reads one: its guarded shape, its step types installed and
  # offered, every loop capped. The first finding refuses it.
  defp coded(draft, graph, ctx) do
    case Code.from_code(JSON.encode!(draft), graph, ctx) do
      {:ok, whole} -> {:ok, whole}
      {:error, [%{message: message} | _rest]} -> invalid(:draft, to_string(message))
    end
  end

  # THE STAMP THE AGENT READ is the workflow's `draft_revision` still: a draft someone saved since
  # is refused, the open builder keeps its work, and the agent reads the draft again.
  defp current(id, stamp, call) do
    case stamp(id, call) do
      ^stamp ->
        :ok

      nil ->
        not_there(id)

      _moved ->
        invalid(
          :stamp,
          plain(
            "default",
            gettext_noop(
              "is stale: someone saved a newer draft since you read it. Read the workflow again and send its draft_revision."
            ),
            []
          )
        )
    end
  end

  defp stamp(id, call) do
    Workflow
    |> Ash.Query.for_read(:read_any, %{}, actor: call.actor)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:draft_revision])
    |> Ash.read_one()
    |> case do
      {:ok, %{draft_revision: revision}} -> revision
      _gone -> nil
    end
  end

  defp invalid(field, message),
    do: {:error, InvalidArgument.exception(field: field, message: message, value: nil)}
end
