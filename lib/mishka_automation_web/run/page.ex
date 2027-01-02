# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Page do
  @moduledoc """
  What One run's page (#57) knows about its run, read once and worked out without another query
  (what it and each of its step runs spent, #266, are aggregates of the same queries):

    * `read/2`, the run as the person may read it, with its workflow, version, site, who started
      and stopped it, its own step runs and those of the branches of its "together" groups and
      of its ways at the same time, a "together" group inside one of those too (a for-each group's
      gate counts its items' branches), its open decision cards, how each of
      its people's cards ended (`card_ends`) and how many newer runs of its workflow started
      since (`loads/0`);
    * `steps/1`, the steps of the definition the run follows, in order, and `lane/1`, each with
      its state in the run: `:done`, `:kept`, `:run`, `:wait`, `:fail`, `:stopped`, `:skipped` or
      `:todo` (not reached), the step run it shows, the meta line under it and, for a person's
      step that is done, its answer's pill in place of "Done" (`answer/1`);
    * `current/1`, the step the record follows when the person picked none; `record/2`, the step
      the record shows; `panel/1`, which panel the state of the run draws;
    * `made/1`, what the run made: the `made` lines its steps handed on (`%{"text", "detail"}` in
      a step's output), else nothing.

  A step's state comes from its newest step run: `succeeded` is done, `kept` kept from before,
  `running` running (stopped once the run ended), `waiting` waits, `failed` failed, `skipped`
  skipped, `cancelled` stopped. A step with no step run is the step a stopped run stopped at, a
  step a finished run did not take (skipped: why, `skipped/3`), or not reached.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Budget, ModelProvider, PipeKind, Plugins, Run, StepRun, StepType, Wait}
  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.Decisions.{Audience, Card, People}
  alias MishkaAutomation.Engine.{CoveredWrites, Sandbox}
  alias MishkaAutomation.Knowledge.StepNotes
  alias MishkaAutomation.Spend.{Gate, GroupCap, ProviderCap}
  alias MishkaAutomation.StepType.Recover
  alias MishkaAutomation.Workflow.{Draft, Parts}
  alias MishkaAutomationWeb.Builder.Library
  alias MishkaAutomationWeb.Run.StepWords

  # The runs its "Run another workflow" steps started that the page names, oldest first; the rest
  # are counted (`child_count`).
  @children_shown 10

  @doc "What the page's read loads on the run."
  @spec loads() :: list()
  def loads do
    step_runs =
      StepRun
      |> Ash.Query.filter(
        is_nil(branch_id) or
          (branch.gate.type == "fan_out" and
             (is_nil(branch.parent_id) or
                (is_nil(branch.parent.parent_id) and branch.parent.gate.type == "fan_out")))
      )
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.load([
        :cost,
        :model_calls,
        :unpriced_calls,
        :cut_calls,
        :tokens,
        :let_on?,
        :agent_told_no_cost?
      ])

    waits = Ash.Query.filter(Wait, state == :open)

    child_runs =
      Run
      |> Ash.Query.select([:id, :number, :workflow_id, :parent_run_id, :inserted_at])
      |> Ash.Query.load(workflow: [:name])
      |> Ash.Query.limit(@children_shown)

    [
      :shown_state,
      :needs_text,
      :needs_at_step,
      :ended_on,
      :started_by_text,
      :current_step_name,
      :newer_count,
      :newest_id,
      :card_ends,
      :tool_card_ends,
      :allowed_refused,
      :cut_at_work,
      :child_count,
      :cost,
      :model_calls,
      :unpriced_calls,
      :tokens,
      :fell_back_calls,
      workflow: [:actor_role, :trigger_kind, :live_version],
      version: [:number, share: [:share, :inserted_at, :finished_at]],
      site: [:name],
      restarted_from: [:number],
      parent_run: [:number, workflow: [:name]],
      child_runs: child_runs,
      step_runs: step_runs,
      waits: waits
    ]
  end

  @doc """
  The run `id` as `actor` may read it, with `loads/0`: `{:error, :not_found}` for a run that is
  gone, or one in a site or a project they cannot see.

  Its row and what is worked out from it (`shown_state`, `ended_on`, the counts) come from one
  query, so a run that ends meanwhile is never read half before and half after. Its step runs and
  waits are read right after that one and may be newer: a run that waits may have no open wait left.
  """
  @spec read(String.t(), map()) :: {:ok, Run.t()} | {:error, :not_found}
  def read(id, actor) do
    with {:ok, %Run{site_id: site_id}} <- one_run(id, select: [:site_id], actor: actor),
         {:ok, %Run{} = run} <- one_run(id, load: loads(), actor: actor, tenant: site_id) do
      {:ok, with_card_read(run, card(run), actor)}
    else
      _not_here -> {:error, :not_found}
    end
  end

  # The one card the page draws says all its reader may read; a run of many items may have many waiting.
  defp with_card_read(run, nil, _actor), do: run

  defp with_card_read(%{waits: waits} = run, %{id: id} = card, actor) do
    read = CoveredWrites.as_read_by(card, actor)
    %{run | waits: Enum.map(waits, &if(&1.id == id, do: read, else: &1))}
  end

  defp one_run(id, opts) do
    {query, opts} = Keyword.split(opts, [:select, :load])

    Run
    |> Ash.Query.for_read(:read_any, %{}, opts)
    |> Ash.Query.build([filter: [id: id]] ++ query)
    |> Ash.read_one()
  end

  ## The steps

  @doc "The steps of the definition the run follows (its own, or its version's), in order."
  @spec steps(Run.t()) :: [map()]
  def steps(%{definition: %{"steps" => steps}}) when is_list(steps), do: steps
  def steps(%{version: %{definition: %{"steps" => steps}}}) when is_list(steps), do: steps
  def steps(_run), do: []

  # The pipes of the definition the run follows: which step leads to which.
  defp edges(%{definition: %{"edges" => edges}}) when is_list(edges), do: edges
  defp edges(%{version: %{definition: %{"edges" => edges}}}) when is_list(edges), do: edges
  defp edges(_run), do: []

  @doc """
  The lane, in the order the run went (`in_order/2`): each step of `steps/1` with its number, its
  kind and the kind's icon (the core `Stepper` draws it in the stop), its state in the run, the
  step run it shows (its newest attempt), its attempts and whether it waits for a person
  (`asks?`) or for room in a budget (`held?`). `not_run` says why a step nothing ran has no log: the
  condition that sent the run another way, the outcome nothing follows, or the run's end before it.
  """
  @spec lane(Run.t()) :: [map()]
  def lane(run) do
    attempts = Enum.group_by(step_runs(run), & &1.step_id)
    gates = gates(run)
    unreached = unreached(run)
    ordered = in_order(run, &reached_at(&1, attempts, gates))
    ends = ends(run)

    for {step, {position, number}} <- Draft.numbered(ordered) do
      tries = Map.get(attempts, step["id"], [])
      last = List.last(tries) || Map.get(gates, step["group"])
      at = at(last, step, run)
      kind = MishkaAutomationWeb.Workflow.Page.step_kind(step["type"])
      answer = answer(last)
      state = run |> state(step, at) |> after_answer(answer)

      %{
        id: step["id"],
        name: step["name"] || step["id"],
        type: step["type"],
        notes?: reads_notes?(step),
        group: step["group"],
        kind: kind,
        icon: MishkaAutomationWeb.Design.step_kind(kind).icon,
        position: position,
        number: number,
        state: state,
        at: at,
        step_run: last,
        attempts: tries,
        pill: answer,
        asks?: at == :person,
        held?: at == :budget,
        not_run: not_run(state, last, step["id"], unreached, run),
        meta:
          waited(at, kind, answer, last, tries) ||
            skipped(state, last, step["id"], unreached) ||
            ended_there(state, step, ends) || meta(at || state, last)
      }
    end
  end

  # What a step that asks a model read first: the lessons in its reach, the notes it looks for.
  defp reads_notes?(%{"settings" => %{"notes" => %{"on" => true}}}), do: true
  defp reads_notes?(step), do: StepNotes.reads_lessons?(step)

  @doc "The receipts the CMS kept of the tools the run's steps called (#341), by their ids."
  @spec receipt_ids(Run.t()) :: [String.t()]
  def receipt_ids(run),
    do: for(%{receipt_id: id} when is_binary(id) <- step_runs(run), uniq: true, do: id)

  @doc """
  The tool `step` of the lane calls once for each item of a "For each item", nil for any other step:
  the run holds none of its items' step runs, so their receipts are counted
  (`MishkaAutomation.Receipts.of_items/3`).
  """
  @spec items_tool(Run.t(), map() | nil) :: String.t() | nil
  def items_tool(run, %{id: id, type: "cms.tool_call", attempts: []}) do
    steps = steps(run)

    if Enum.any?(steps, &(&1["type"] == "for_each")),
      do: Enum.find_value(steps, &(&1["id"] == id && &1["settings"]["tool"]))
  end

  def items_tool(_run, _step), do: nil

  @doc """
  `lane` with the receipt of each step (`:receipt`, nil for none), from `receipts`, by id, those the
  reader may read. A step whose receipt failed says so in its meta line, whatever its own state.
  """
  @spec with_receipts([map()], %{String.t() => map()}) :: [map()]
  def with_receipts(lane, receipts) do
    for step <- lane do
      receipt = Map.get(receipts, step.step_run && step.step_run.receipt_id)
      %{step | meta: receipt_meta(step.meta, receipt)} |> Map.put(:receipt, receipt)
    end
  end

  defp receipt_meta(meta, %{status: :failed}),
    do: [meta, gettext("receipt failed")] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  defp receipt_meta(meta, _receipt), do: meta

  # What a step of a group says of the branches that ended on an outcome nothing follows: its own
  # outcome in a together group, how many of the items in a for-each.
  defp ended_there(:done, %{"id" => id, "group" => group}, ends) do
    case Enum.find(
           ends,
           &(&1.group == group or Enum.any?(&1.first, fn end_ -> end_.step_id == id end))
         ) do
      %{each?: true, group: ^group} = mark ->
        gettext("{$count} of {$total} items with a warning", count: mark.count, total: mark.total)

      %{each?: false, first: first} ->
        Enum.find_value(first, fn
          %{step_id: ^id, outcome: outcome} ->
            gettext("ended with \"{$outcome}\"", outcome: PipeKind.name(outcome))

          _other ->
            nil
        end)

      _none ->
        nil
    end
  end

  defp ended_there(_state, _step, _ends), do: nil

  # The marks the run keeps of its groups (`MishkaAutomation.Engine.EndedOn`), in the steps' order.
  defp ends(%{data: %{"branches_ended_on" => %{} = marks}} = run) do
    steps = steps(run)
    names = Map.new(steps, &{&1["id"], &1["name"] || &1["id"]})
    each = for %{"type" => "for_each", "group" => group} <- steps, do: group

    for %{"id" => id, "group" => group} <- steps, %{} = mark <- [marks[id]] do
      %{
        group: group,
        name: group_name(run, group),
        each?: group in each,
        count: mark["count"],
        total: mark["total"],
        first:
          for(
            ended <- mark["first"],
            do: %{
              key: ended["key"],
              step_id: ended["step"],
              step: names[ended["step"]] || ended["step"],
              outcome: ended["outcome"]
            }
          )
      }
    end
  end

  defp ends(_run), do: []

  defp group_name(%{definition: %{"groups" => groups}}, key) when is_list(groups),
    do: name_of(groups, Parts.group_of(key))

  defp group_name(%{version: %{definition: %{"groups" => groups}}}, key) when is_list(groups),
    do: name_of(groups, Parts.group_of(key))

  defp group_name(_run, key), do: key

  defp name_of(groups, key),
    do: Enum.find_value(groups, key, &(&1["key"] == key && &1["name"]))

  # Why a finished run did not take a step: the outcome it ended on had no path to it, a condition
  # it passed was false, or it went another way (a failure path of a step that went well).
  defp skipped(:skipped, nil, id, %{after_end: after_end} = why) do
    cond do
      id in after_end ->
        gettext("\"{$outcome}\" led nowhere", outcome: PipeKind.name(why.outcome))

      is_map_key(why.empty, id) ->
        empty_words(why.empty[id])

      turn = turn(id, why) ->
        went(turn)

      true ->
        gettext("not on this run's path")
    end
  end

  defp skipped(_state, _step_run, _id, _why), do: nil

  @doc """
  Why nothing ran each step a finished run left out, by its id, in the short words of its lane ("the list
  was empty", "the run went to “Send”"): what the workflow's own lane says of its newest run. `%{}` for a run
  that has not finished well.
  """
  @spec left_out(map()) :: %{String.t() => String.t()}
  def left_out(%{state: :succeeded} = run) do
    ran = MapSet.new(step_runs(run), & &1.step_id)
    why = unreached(run)

    for %{"id" => id} <- steps(run),
        id not in ran,
        into: %{},
        do: {id, skipped(:skipped, nil, id, why)}
  end

  def left_out(_run), do: %{}

  @doc "What a finished run says when it ended in a group whose list was empty or not there, else nil."
  @spec nothing_done(Run.t()) :: String.t() | nil
  def nothing_done(%{current_step_id: last} = run) do
    case empty(run) do
      %{^last => path} -> nothing_at(path)
      _none -> nil
    end
  end

  # The record's sentence for a step nothing ran, nil for one that ran or is still to come.
  defp not_run(:skipped, nil, id, %{after_end: after_end} = why, run) do
    cond do
      id in after_end ->
        gettext(
          ~s(Skipped. "{$step}" ended with "{$outcome}", and no path follows that. The step did not run and cost nothing.),
          step: step_name(run, run.current_step_id),
          outcome: PipeKind.name(why.outcome)
        )

      is_map_key(why.empty, id) ->
        nothing_at(why.empty[id])

      turn = turn(id, why) ->
        turned(turn)

      true ->
        gettext("Skipped. The run went another way. The step did not run and cost nothing.")
    end
  end

  defp not_run(:stopped, nil, _id, _why, _run),
    do: gettext("The run was stopped before this step ran. It cost nothing.")

  defp not_run(:todo, nil, _id, _why, %{state: state}) when state in [:failed, :cancelled],
    do: gettext("The run ended before this step. The step did not run and cost nothing.")

  defp not_run(_state, _step_run, _id, _why, _run), do: nil

  defp turned(%{outcome: "true", rule: rule}) do
    gettext(
      "Skipped. The condition {$rule} was true, so the run went another way. The step did not run and cost nothing.",
      rule: rule
    )
  end

  defp turned(%{to: step, rule: rule}) when is_binary(step) do
    gettext(
      "Skipped. The condition {$rule} was false, so the run went to \"{$step}\". The step did not run and cost nothing.",
      rule: rule,
      step: step
    )
  end

  defp turned(%{rule: rule}) do
    gettext(
      "Skipped. The condition {$rule} was false. The step did not run and cost nothing.",
      rule: rule
    )
  end

  defp empty_words(nil), do: gettext("the list was empty")
  defp empty_words(path), do: gettext("{$path} was not there", path: path)

  defp nothing_at(nil), do: gettext("The list was empty, so nothing was done.")

  defp nothing_at(path),
    do:
      gettext(
        "The run held nothing at {$path}, so there was no list to go through and nothing was done.",
        path: path
      )

  # The last condition the run answered on its way to the step: the one that sent it elsewhere.
  defp turn(id, %{turns: turns}), do: Enum.find(turns, &(id in &1.after))

  defp step_name(run, id),
    do: Enum.find_value(steps(run), id, &(&1["id"] == id && &1["name"]))

  # The way the run took in place of the step, as its condition sent it.
  defp went(%{to: nil, outcome: "true"}), do: StepWords.short(:skipped)
  defp went(%{to: nil}), do: gettext("its condition was not met")
  defp went(%{to: step}), do: gettext("the run went to \"{$step}\"", step: step)

  # What lies after the step the run ended on (`ended_on`), and after each condition that ran.
  defp unreached(%{state: :succeeded} = run) do
    next = Enum.group_by(edges(run), & &1["from"], & &1["to"])
    rules = for %{"type" => "condition"} = step <- steps(run), into: %{}, do: {step["id"], step}

    ran = run |> own_step_runs() |> Enum.map(& &1.step_id)

    turns =
      for %{step_id: id, outcome: outcome} <- run |> step_runs() |> Enum.reverse(),
          step = rules[id] do
        later = after_steps([id], next)
        %{outcome: outcome, rule: rule(step), after: later, to: went_to(run, ran, later)}
      end

    %{
      outcome: run.ended_on,
      after_end: after_steps(run.ended_on && [run.current_step_id], next),
      turns: turns,
      empty: empty(run)
    }
  end

  defp unreached(_run), do: nil

  # The name of the first step a person made that ran among `later`, nil when none did.
  defp went_to(run, ran, later) do
    with id when is_binary(id) <-
           Enum.find(ran, &(&1 in later and not Draft.made?(%{"id" => &1}))),
         do: step_name(run, id)
  end

  # The steps of each group that went through no item, by id: nil for an empty list, else the path the
  # run held nothing at.
  defp empty(%{data: %{"steps" => done}} = run) when is_map(done) do
    groups =
      for %{"type" => "for_each", "id" => id, "group" => group} <- steps(run),
          %{"output" => %{"branches" => 0} = output} <- [done[id]],
          into: %{},
          do: {group, output["no_value"]}

    for %{"id" => id, "group" => group} <- steps(run),
        is_map_key(groups, group),
        into: %{},
        do: {id, groups[group]}
  end

  defp empty(_run), do: %{}

  # A condition in the builder's words, `input.topic == "x"`; one written as a script by its name.
  defp rule(%{"settings" => %{"rules" => [_one | _more] = rules} = settings}) do
    between = if settings["match"] == "any", do: gettext("or"), else: gettext("and")

    Enum.map_join(rules, " #{between} ", fn rule ->
      PipeRule.text(%{
        "value" => rule["path"],
        "is" => rule["op"],
        "compared_with" => compared(rule["value"])
      })
    end)
  end

  defp rule(step), do: ~s("#{step["name"] || step["id"]}")

  defp compared(value) when is_binary(value) or is_nil(value), do: value
  defp compared(value), do: JSON.encode!(value)

  @doc """
  The ids of the steps some path of `edges` leads to from the step `from`, each once: what did not
  run when a run ended there on an outcome nothing follows.
  """
  @spec after_step(String.t(), [map()]) :: [String.t()]
  def after_step(from, edges),
    do: after_steps([from], Enum.group_by(edges, & &1["from"], & &1["to"]))

  defp after_steps(from, next), do: after_steps(from || [], next, [])
  defp after_steps([], _next, seen), do: seen

  defp after_steps([id | rest], next, seen) do
    new = next |> Map.get(id, []) |> Enum.uniq() |> Kernel.--(seen)
    after_steps(new ++ rest, next, new ++ seen)
  end

  # When the run first reached `step`, nil when it never did. The steps of a group that runs in
  # branches keep the time of their gate, so they stand together in the definition's order.
  defp reached_at(step, attempts, gates) do
    case {gates[step["group"]], attempts[step["id"]]} do
      {%{inserted_at: at}, _tries} -> at
      {nil, [%{inserted_at: at} | _more]} -> at
      _never -> nil
    end
  end

  # The steps as the run went through them: those it reached by the time it first did, each after
  # the steps it passed by on the way (a condition's other side), then those it never reached. So a
  # step a pipe led to, such as the one after an error, stands where it ran and not at the end.
  defp in_order(run, reached_at) do
    steps = Enum.with_index(steps(run))
    index = Map.new(steps, fn {step, at} -> {step["id"], at} end)
    timed = Enum.map(steps, fn {step, at} -> {step, at, reached_at.(step)} end)
    {reached, never} = Enum.split_with(timed, fn {_step, _at, time} -> time end)
    led = run |> edges() |> led_from(index)
    never = Map.new(never, fn {step, at, _none} -> {step["id"], {at, step}} end)

    {ordered, left} =
      reached
      |> Enum.sort_by(fn {_step, at, time} -> {DateTime.to_unix(time, :microsecond), at} end)
      |> Enum.reduce({[], never}, fn {step, _at, _time}, {ordered, left} ->
        passed = passed([step["id"]], led, left, %{})
        {[step | in_place(passed) ++ ordered], Map.drop(left, Map.keys(passed))}
      end)

    Enum.reverse(in_place(left) ++ ordered)
  end

  # Newest first, as the list they go in front of.
  defp in_place(steps),
    do: steps |> Map.values() |> Enum.sort_by(&elem(&1, 0), :desc) |> Enum.map(&elem(&1, 1))

  # Which steps lead to each step, a pipe that goes back in the definition left out.
  defp led_from(edges, index) do
    for %{"from" => from, "to" => to} <- edges,
        is_map_key(index, from) and is_map_key(index, to),
        index[from] < index[to],
        reduce: %{} do
      led -> Map.update(led, to, [from], &[from | &1])
    end
  end

  # The steps of `left` that lead to a step by way of steps never reached.
  defp passed([], _led, _left, found), do: found

  defp passed([id | queue], led, left, found) do
    more = for from <- Map.get(led, id, []), left[from], not is_map_key(found, from), do: from
    passed(more ++ queue, led, left, Map.merge(found, Map.take(left, more)))
  end

  defp step_runs(%{step_runs: rows}) when is_list(rows), do: rows
  defp step_runs(_run), do: []

  # The run's own step runs, outside any branch: what the run took, made and kept.
  defp own_step_runs(run), do: run |> step_runs() |> Enum.filter(&is_nil(&1.branch_id))

  # A step of a "together" group shows its own branch's step runs (`loads/0`); a step of a
  # for-each group runs once per item, so it shows its gate's state and counts, by its group.
  defp gates(run) do
    groups = Map.new(steps(run), &{&1["id"], &1["group"]})

    for %{branches_total: total, step_id: id} = gate <- step_runs(run),
        total > 0,
        group = groups[id],
        not is_nil(group),
        into: %{},
        do: {group, gate}
  end

  @doc """
  Where `step` of `run` stands, from its newest step run (`MishkaAutomationWeb.Run.StepWords.at/2`),
  nil when nothing ran it: a run stopped at a failed step stopped there, and a person's step that sent
  the run back for changes asks `:again`. The run holds its open waits. The lane here and the one of the
  workflow's page ask it.
  """
  @spec at(map() | nil, map(), map()) :: StepWords.at() | nil
  def at(nil, _step, _run), do: nil

  def at(step_run, step, run) do
    cond do
      stopped_at(run, step_run) == :stopped -> :cancelled
      asks_again?(step_run, run) -> :again
      true -> StepWords.at(step_run, facts(step_run, step, run))
    end
  end

  @doc """
  Whether `step_run` is a person's step that sent `run` back for changes, so it asks again once the
  run comes to it. A pipe of its own for "changes" may lead on instead: then it does not.
  """
  @spec asks_again?(map(), map()) :: boolean()
  def asks_again?(%{state: :succeeded, outcome: "changes", type: type, step_id: id}, run) do
    run.state in [:queued, :running, :waiting] and Library.kind(type) == :human and
      comes_back?(edges(run), id)
  end

  def asks_again?(_step_run, _run), do: false

  defp comes_back?(edges, id) do
    case for(%{"from" => ^id, "to" => to, "on" => "changes"} <- edges, do: to) do
      [] -> true
      ways -> is_map_key(ahead(ways, Enum.group_by(edges, & &1["from"], & &1["to"]), %{}), id)
    end
  end

  # Every step the run may come to from the steps `ways`, themselves too, as the keys of a map.
  defp ahead([], _next, seen), do: seen

  defp ahead([id | ways], next, seen) do
    case is_map_key(seen, id) do
      true -> ahead(ways, next, seen)
      false -> ahead(Map.get(next, id, []) ++ ways, next, Map.put(seen, id, true))
    end
  end

  defp state(%{state: :cancelled, current_step_id: id}, %{"id" => id}, nil), do: :stopped
  defp state(%{state: :succeeded}, _step, nil), do: :skipped
  defp state(_run, _step, nil), do: :todo
  defp state(_run, _step, at), do: StepWords.state(at)

  # Stopped there after a person's no, never well done, whatever the no led to; and after asked changes
  # once the run comes back no more.
  defp after_answer(_state, %{tone: :bad}), do: :stopped
  defp after_answer(:done, %{tone: :info}), do: :stopped
  defp after_answer(state, _answer), do: state

  # What `StepWords.at/2` asks of the run.
  defp facts(step_run, step, run) do
    %{
      over?: run.state in [:failed, :cancelled],
      asks?: asks?(step_run, run),
      held?: held?(step_run, run),
      needs?: waits?(run, step_run, :needs),
      called?: waits?(run, step_run, :subflow),
      outside?: waits?(run, step_run, :outside),
      try: next_try(step_run, step["retry"], run)
    }
  end

  # A failed try is followed by another one while its pause is open (the wait of the step the
  # engine opens for it, whatever the step's settings say since), and in the moment after it, until
  # the next one is recorded.
  defp next_try(%{state: :failed, attempt: attempt} = step_run, retry, run) do
    most = most_tries(retry)

    cond do
      waits?(run, step_run, :retry) -> {attempt + 1, max(most, attempt + 1)}
      attempt < most and goes_on?(run, step_run) -> {attempt + 1, most}
      true -> nil
    end
  end

  defp next_try(_step_run, _retry, _run), do: nil

  defp most_tries(%{"max_attempts" => most}) when is_integer(most), do: most
  defp most_tries(_retry), do: 1

  defp goes_on?(%{state: state, current_step_id: at}, %{step_id: id}),
    do: state in [:queued, :running] and at == id

  @doc """
  `:stopped` for the step a stopped run stopped at though its record says failed, as when a person
  said no to its level's card: it is named as its run is. Nil for any other step run.
  """
  @spec stopped_at(map(), map()) :: :stopped | nil
  def stopped_at(%{state: :cancelled, current_step_id: id}, %{state: :failed, step_id: id}),
    do: :stopped

  def stopped_at(_run, _step_run), do: nil

  @doc """
  The meta line under a step of the lane that stands `at`, or in the lane's state for a step
  nothing ran (#57's table of step states).
  """
  @spec meta(StepWords.at() | atom(), map() | nil) :: String.t() | nil
  def meta(at, %{branches_total: total} = gate)
      when total > 0 and at in [:succeeded, :running, :branches],
      do: gate_counts(gate)

  def meta(:succeeded, step_run), do: took(step_run)
  def meta(at, _step_run), do: StepWords.short(at)

  defp held?(step_run, run), do: waits?(run, step_run, :budget)

  # Whether an open wait of the run holds the step for `purpose`, or for the run it started
  # (`:subflow`, the wait's kind).
  defp waits?(%{waits: waits}, %{step_id: id}, purpose) when is_list(waits),
    do: Enum.any?(waits, &(purpose in [&1.purpose, &1.kind] and &1.step_id == id))

  defp waits?(_run, _step_run, _purpose), do: false

  # A person's step that woke says, under its answer's pill, how long it waited for the answer:
  # from the try that sent the card to the one that woke; that it asks again, when it does.
  defp waited(:again, _kind, _answer, last, _tries), do: meta(:again, last)

  defp waited(_at, :human, %{}, last, tries) do
    sent = Enum.find(tries, last, &(&1.key == last.key))
    took(%{inserted_at: sent.inserted_at, finished_at: last.finished_at})
  end

  defp waited(_at, _kind, _answer, _last, _tries), do: nil

  @doc """
  How the step run of a person's step ended, or of a step that did not go well, as the lane's pill, the record's pill and "What each
  step did" say it: its words and tone (`%{label, tone}`), the tones of a card's answer on the
  Decisions page. "Approved" and "Answered" `:ok`, "Changes asked" `:info`, "Rejected" `:bad`,
  "Ended, no answer" `:mute`. Any other step that ended on an outcome of its own that did not go
  well (`failures` of its type) says so, `:warn`: "Ended: no tools", as one its checks kept from
  going on does: "Held by its checks", or "Went on, its checks still open" once a person let it (`let_on?`,
  loaded). Nil for any other step run.
  """
  @spec answer(map() | nil) :: %{label: String.t(), tone: atom()} | nil
  def answer(%{state: :succeeded, held: held, let_on?: true}) when is_binary(held),
    do: %{label: gettext("Went on, its checks still open"), tone: :warn}

  def answer(%{state: :succeeded, held: held}) when is_binary(held),
    do: %{label: gettext("Held by its checks"), tone: :warn}

  def answer(%{state: :succeeded, type: type} = step_run) do
    case Library.kind(type) do
      :human -> answer_of(step_run)
      _other -> refused_of(step_run) || short_of(step_run)
    end
  end

  def answer(_step_run), do: nil

  @doc """
  The words of a step run that ended but did not go well (`answer/1`'s `:warn`: "Ended: no tools"),
  nil for any other.
  """
  @spec fell_short(map() | nil) :: String.t() | nil
  def fell_short(step_run) do
    case answer(step_run) do
      %{tone: :warn, label: label} -> label
      _went_well -> nil
    end
  end

  # A step a person did not let run, whose own pipe took the no.
  defp refused_of(%{outcome: "rejected", level_gate: :refused} = step_run),
    do: answer_of(step_run)

  defp refused_of(_step_run), do: nil

  defp answer_of(%{output: %{"timeout" => true}}), do: ended()
  defp answer_of(%{outcome: "timed_out"}), do: ended()
  defp answer_of(%{outcome: "approved"}), do: %{label: gettext("Approved"), tone: :ok}
  defp answer_of(%{outcome: "rejected"}), do: %{label: gettext("Rejected"), tone: :bad}
  defp answer_of(%{outcome: "answered"}), do: %{label: gettext("Answered"), tone: :ok}
  defp answer_of(%{outcome: "changes"}), do: %{label: gettext("Changes asked"), tone: :info}

  defp answer_of(%{type: "recover", outcome: way}) when way in ["again", "carry_on"],
    do: %{label: Recover.label(way), tone: :ok}

  defp answer_of(_step_run), do: nil

  defp ended, do: %{label: gettext("Ended, no answer"), tone: :mute}

  defp short_of(step_run) do
    outcome = Map.get(step_run, :outcome)

    if StepType.fell_short?(step_run.type, outcome),
      do: %{label: gettext("Ended: {$outcome}", outcome: PipeKind.name(outcome)), tone: :warn}
  end

  # A person's step that waits always waits for its answer; any other step does while its own card
  # is open (an agent that asks before it uses a tool, a failed step a person looks at first).
  defp asks?(%{type: type, step_id: id, state: state}, run),
    do:
      (state == :waiting and Library.kind(type) == :human) or
        Enum.any?(cards(run), &(&1.step_id == id))

  @doc "A gate's counts: \"7 of 10 branches\"."
  @spec gate_counts(map()) :: String.t()
  def gate_counts(%{branches_ok: ok, branches_failed: failed, branches_total: total}),
    do: gettext("{$done} of {$total} branches", done: ok + failed, total: total)

  @doc "The time a step run took: its own run time, else from its start to its end."
  @spec took(map() | nil) :: String.t() | nil
  def took(step_run) do
    case took_ms(step_run) do
      nil -> nil
      ms -> ms(ms)
    end
  end

  defp took_ms(%{run_ms: ms}) when is_integer(ms) and ms > 0, do: ms

  defp took_ms(%{inserted_at: %DateTime{} = start, finished_at: %DateTime{} = finish}),
    do: finish |> DateTime.diff(start, :millisecond) |> max(0)

  defp took_ms(_step_run), do: nil

  @doc ~s(Milliseconds as the pages say them: "640 ms", "2.4 s", "3m 5s", "1h 2m".)
  @spec ms(non_neg_integer()) :: String.t()
  def ms(ms) when ms < 1000, do: gettext("{$n} ms", n: ms)
  def ms(ms) when ms < 60_000, do: gettext("{$n} s", n: Float.round(ms / 1000, 1))

  def ms(ms) when ms < 3_600_000,
    do: gettext("{$m}m {$s}s", m: div(ms, 60_000), s: div(rem(ms, 60_000), 1000))

  def ms(ms),
    do: gettext("{$h}h {$m}m", h: div(ms, 3_600_000), m: div(rem(ms, 3_600_000), 60_000))

  ## The step the record shows

  @doc """
  The step the record follows when the person picked none: the step the run is at, else its
  newest step that ran, else its first.
  """
  @spec current([map()], Run.t()) :: map() | nil
  def current(lane, %{current_step_id: id}) when is_binary(id) do
    Enum.find(lane, &(&1.id == id)) || last_ran(lane)
  end

  def current(lane, _run), do: last_ran(lane)

  defp last_ran(lane) do
    lane
    |> Enum.filter(& &1.step_run)
    |> Enum.max_by(& &1.step_run.inserted_at, DateTime, fn -> List.first(lane) end)
  end

  @doc "The step `picked` names in the lane, else the one it follows (`current/2`)."
  @spec record([map()], Run.t(), String.t() | nil) :: {map() | nil, boolean()}
  def record(lane, run, picked) do
    case picked && Enum.find(lane, &(&1.id == picked)) do
      nil -> {current(lane, run), false}
      step -> {step, true}
    end
  end

  ## The panel under the lane

  @doc "The panel the run's state draws: `:held` (it waits its turn), `:needs` (for a tool that is off), `:running`, `:waiting` (a person), `:budget` (room in a budget), `:timer` (its own time), `:failed`, `:finished`, `:sandbox`, `:stopped` or `:skipped` (ADR 0020)."
  @spec panel(Run.t()) :: atom()
  def panel(%{shown_state: :held}), do: :held
  def panel(%{shown_state: :run}), do: :running

  def panel(%{shown_state: :wait}), do: :waiting
  def panel(%{shown_state: :needs}), do: :needs
  def panel(%{shown_state: :budget}), do: :budget
  def panel(%{shown_state: :timer}), do: :timer

  def panel(%{shown_state: :fail}), do: :failed
  def panel(%{shown_state: :stopped}), do: :stopped
  def panel(%{shown_state: :skipped}), do: :skipped
  def panel(%{sandbox: true}), do: :sandbox
  def panel(_run), do: :finished

  @doc "The share of a going run's steps done, from 0 to under 100: the step it is at is not done."
  @spec percent(Run.t()) :: non_neg_integer()
  def percent(%{steps_total: total, steps_done: done}) when total > 0,
    do: round(min(done, total - 1) / total * 100)

  def percent(_run), do: 0

  @doc """
  The steps of a sandbox run's `lane/1` that really reached something, in its order, each with what
  (`MishkaAutomation.Engine.Sandbox.reached/1`): `:model`, or `:outside`. Its tries count, not only
  the last one.
  """
  @spec for_real([map()]) :: [{map(), :model | :outside}]
  def for_real(lane) do
    for %{attempts: tries} = step <- lane,
        reached = tries |> Enum.map(&Sandbox.reached/1) |> Enum.reject(&is_nil/1),
        reached != [],
        do: {step, if(:model in reached, do: :model, else: :outside)}
  end

  @doc """
  What the run made: every `made` line its steps handed on (`%{"text" => ..., "detail" => ...,
  "link" => ...}` in a step's output, `MishkaAutomation.StepType.Made`), in the order the steps
  ran. A link is kept only when it is a path on the site itself. What a step made in more than one
  round, such as a coding task a person sent back, is one line, as its last round says it, with how
  many rounds it took.
  """
  @spec made(Run.t()) :: [map()]
  def made(run) do
    lines =
      for %{step_id: step, output: %{"made" => lines}} <- own_step_runs(run),
          is_list(lines),
          {%{"text" => text} = line, place} when is_binary(text) <- Enum.with_index(lines) do
        link = MishkaAutomation.StepType.Made.local(line["link"])
        {{step, place, link || make_ref()}, %{text: text, detail: line["detail"], link: link}}
      end

    rounds = Enum.group_by(lines, &elem(&1, 0), &elem(&1, 1))
    for {key, _line} <- Enum.uniq_by(lines, &elem(&1, 0)), do: last_round(rounds[key])
  end

  defp last_round([line]), do: line

  defp last_round(rounds) do
    line = List.last(rounds)
    said = gettext("{$count :number} rounds", count: length(rounds))
    %{line | detail: [line.detail, said] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")}
  end

  @doc """
  The line a finished run ended on, when its last step wrote one at `warn` or `error`
  (`MishkaAutomation.StepType.Log`): the run did what it was built to do, and says here what it
  could not. One that ended on an outcome that did not go well, or that no path follows
  (`ended_on`), names the step and the outcome, says why (its type's
  `c:MishkaAutomation.StepType.ended_text/2`, or a refusal's own sentence) and how many steps after
  it did not run. Then each step nobody answered in time, whose own path the run went on by
  (`no_answer/1`), each step that went on over a check that did not pass, and each group with branches
  that ended so: which ones, or how many items and the first few. Nil for any other end, and for a run that
  has not finished.
  """
  @spec ended_on(Run.t()) :: String.t() | nil
  def ended_on(%{state: :succeeded, ended_on: outcome, current_step_id: id} = run)
      when is_binary(outcome) do
    last = run |> own_step_runs() |> Enum.reverse() |> Enum.find(&(&1.step_id == id))

    said([
      named_end(run, outcome),
      why_ended(last, outcome),
      not_run(run) | no_answer(run) ++ left_open(run)
    ])
  end

  def ended_on(%{state: :succeeded} = run),
    do: said([warned(run) | no_answer(run) ++ left_open(run)])

  def ended_on(_run), do: nil

  @doc """
  A sentence for each step of a finished run that nobody answered in time and whose own path the run
  went on by: a coding agent's task nobody took ("late"), a card that ended with no answer. The step a
  run ended on is told by `ended_on/1`.
  """
  @spec no_answer(Run.t()) :: [String.t()]
  def no_answer(run) do
    names = Map.new(steps(run), &{&1["id"], &1["name"] || &1["id"]})
    last = Map.get(run, :ended_on) && run.current_step_id

    for %{step_id: id} = step_run <- own_step_runs(run),
        id != last,
        no_answer?(step_run),
        uniq: true do
      gettext(
        ~s(Nobody answered "{$step}" in time, so the run went on by the {$path} path.),
        step: names[id] || id,
        path: PipeKind.name(step_run.outcome)
      )
    end
  end

  defp no_answer?(%{state: :succeeded, outcome: outcome}) when outcome in ["late", "timed_out"],
    do: true

  defp no_answer?(%{state: :succeeded, outcome: "" <> _, output: %{"timeout" => true}}), do: true
  defp no_answer?(_step_run), do: false

  defp said(sentences) do
    case Enum.reject(sentences, &is_nil/1) do
      [] -> nil
      said -> Enum.join(said, " ")
    end
  end

  # What its last step wrote at `warn` or `error`.
  defp warned(run) do
    case run |> own_step_runs() |> List.last() do
      %{type: "flow.log", output: %{"level" => level, "message" => message}}
      when level in ["warn", "error"] and is_binary(message) ->
        message

      _other ->
        nil
    end
  end

  # What the run went on over: checks of its steps, then ends in its groups.
  defp left_open(run), do: checks_open(run) ++ groups_ended(run)

  defp checks_open(%{data: %{"checked" => %{} = checked}} = run) do
    for %{"id" => id} = step <- steps(run),
        %{"open" => open} when open > 0 <- [checked[id]] do
      gettext(
        ~s|.input {$count :number}\n.match $count\none {{"{$step}" went on with 1 check that did not pass.}}\n* {{"{$step}" went on with {$count} checks that did not pass.}}|,
        step: step["name"] || id,
        count: open
      )
    end
  end

  defp checks_open(_run), do: []

  defp groups_ended(run), do: run |> ends() |> Enum.map(&group_ended/1)

  defp group_ended(%{each?: true, count: count, first: first} = mark) do
    items = Enum.map(first, &item_ended/1)

    ends =
      case count - length(first) do
        0 -> items
        left -> items ++ [gettext("and {$count} more", count: left)]
      end

    gettext(
      ~s(In "{$group}", {$count} of {$total} items ended with a warning: {$ends}.),
      group: mark.name,
      count: count,
      total: mark.total,
      ends: Enum.join(ends, ", ")
    )
  end

  defp group_ended(%{first: first, name: name}) do
    ends =
      Enum.map_join(
        first,
        ", ",
        &gettext(~s("{$step}" ended with "{$outcome}"),
          step: &1.step,
          outcome: PipeKind.name(&1.outcome)
        )
      )

    gettext(~s(In "{$group}", {$ends}.), group: name, ends: ends)
  end

  # Its place in the list as a person counts it, from 1.
  defp item_ended(%{key: key, step: step, outcome: outcome}),
    do:
      gettext(~s(item {$place} at "{$step}" with "{$outcome}"),
        place: String.to_integer(key) + 1,
        step: step,
        outcome: PipeKind.name(outcome)
      )

  defp why_ended(%{output: %{"refused" => true, "why" => why}}, _outcome) when is_binary(why),
    do: why

  defp why_ended(%{type: type, output: output}, outcome) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :ended_text, 2) do
      module.ended_text(outcome, output || %{})
    else
      _says_nothing -> nil
    end
  end

  defp why_ended(_none, _outcome), do: nil

  defp named_end(run, outcome),
    do:
      gettext(~s("{$step}" ended with "{$outcome}".),
        step: run.current_step_name || run.current_step_id,
        outcome: PipeKind.name(outcome)
      )

  defp not_run(run) do
    ran = Enum.map(step_runs(run), & &1.step_id)

    case length(unreached(run).after_end -- ran) do
      0 ->
        nil

      count ->
        gettext(
          ".input {$count :number}\n.match $count\none {{No path follows that, so the step after it did not run.}}\n* {{No path follows that, so the {$count} steps after it did not run.}}",
          count: count
        )
    end
  end

  @doc "The sum of the steps' run times: how long the run took (#57: \"It took\")."
  @spec took_all(Run.t()) :: String.t()
  def took_all(run) do
    run
    |> own_step_runs()
    |> Enum.reject(&(&1.state == :kept))
    |> Enum.reduce(0, &((took_ms(&1) || 0) + &2))
    |> ms()
  end

  @doc """
  How long the run waited beside its work (`took_all/1`): for an answer, for a task of a coding agent, or
  for its time, each step from its first try to the one that woke it. Nil under a second.
  """
  @spec waited_all(Run.t()) :: String.t() | nil
  def waited_all(run) do
    waited =
      run
      |> own_step_runs()
      |> Enum.reject(&(&1.state == :kept or is_nil(&1.finished_at)))
      |> Enum.group_by(& &1.key)
      |> Enum.sum_by(fn {_key, tries} -> waited_ms(tries) end)

    if waited >= 1000, do: ms(waited)
  end

  defp waited_ms(tries) do
    from = tries |> Enum.map(& &1.inserted_at) |> Enum.min(DateTime)
    to = tries |> Enum.map(& &1.finished_at) |> Enum.max(DateTime)
    worked = Enum.sum_by(tries, &(took_ms(&1) || 0))
    max(DateTime.diff(to, from, :millisecond) - worked, 0)
  end

  @doc """
  What its people did, in the finished sentence: how many approvals, answers and rejections there
  were, how many cards ended with no answer and how often it was sent back, in every branch
  (`card_ends`, the level's gates too: one step may ask before it runs and again on its result, so
  the cards are counted, never told as steps), then how often they let its agents use a tool (`tool_card_ends`) and how
  many of those calls were refused after it (`allowed_refused`);
  "A person was asked." when it asked one with none of those, or "Nobody had to be asked.". Nil for a run
  that waited for somebody who never came, which `ended_on/1` tells.
  """
  @spec asked_text(Run.t()) :: String.t() | nil
  def asked_text(run) do
    said =
      said(ends(run, :card_ends), &card_end/2) ++
        said(ends(run, :tool_card_ends), &tool_end/2) ++ refused_after(run)

    case {said, asked?(run)} do
      {[], true} -> gettext("A person was asked.")
      {[], false} -> if not came_late?(run), do: gettext("Nobody had to be asked.")
      {said, _asked?} -> Enum.join(said, " ")
    end
  end

  defp came_late?(run), do: run |> own_step_runs() |> Enum.any?(&no_answer?/1)

  defp refused_after(%{allowed_refused: count}) when is_integer(count) and count > 0,
    do: [
      gettext(
        ".input {$count :number}\n.match $count\none {{One of the calls they allowed was then refused, so it did not run.}}\n* {{{$count} of the calls they allowed were then refused, so they did not run.}}",
        count: count
      )
    ]

  defp refused_after(_run), do: []

  defp ends(run, name), do: run |> Map.get(name) |> List.wrap() |> Enum.frequencies()

  defp said(counts, sentence) do
    for kind <- [:approved, :answered, :changes, :rejected, nil],
        count = Map.get(counts, kind, 0),
        count > 0,
        do: sentence.(kind, count)
  end

  defp tool_end(:approved, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A person let an agent use its tools once.}}\n* {{A person let an agent use its tools {$count} times.}}",
        count: count
      )

  defp tool_end(:rejected, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A person said no to an agent's tools once.}}\n* {{A person said no to an agent's tools {$count} times.}}",
        count: count
      )

  defp tool_end(kind, count), do: card_end(kind, count)

  defp card_end(:approved, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A person approved one step.}}\n* {{There were {$count} approvals.}}",
        count: count
      )

  defp card_end(:answered, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One question was answered.}}\n* {{{$count} questions were answered.}}",
        count: count
      )

  defp card_end(:changes, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The run was sent back for changes once.}}\n* {{The run was sent back for changes {$count} times.}}",
        count: count
      )

  defp card_end(:rejected, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One step was rejected.}}\n* {{There were {$count} rejections.}}",
        count: count
      )

  defp card_end(nil, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One card ended with no answer.}}\n* {{{$count} cards ended with no answer.}}",
        count: count
      )

  defp asked?(%{asked: true}), do: true
  defp asked?(run), do: Enum.any?(step_runs(run), &(Library.kind(&1.type) == :human))

  @doc "How many steps run again after the step a run was started again from."
  @spec kept_count(Run.t()) :: non_neg_integer()
  def kept_count(run), do: Enum.count(own_step_runs(run), &(&1.state == :kept))

  @doc "The open decision card of a waiting run, or nil."
  @spec card(Run.t()) :: map() | nil
  def card(run), do: run |> cards() |> List.first()

  defp cards(%{waits: waits}) when is_list(waits), do: Enum.filter(waits, &(&1.kind == :decision))
  defp cards(_run), do: []

  @doc """
  The answers from outside `run` waits for (`MishkaAutomation.Engine.Outside`), the one whose time ends
  first at the top: each its `step`'s name, `for` whom, `until` when at the latest, and what its step type
  says of it (`text`, the `title` of what waits, `path` and `fix`, nil when it says nothing). One read of the step type for each type.
  """
  @spec outside(Run.t()) :: [map()]
  def outside(%{waits: waits, site_id: site_id} = run) when is_list(waits) do
    names = Map.new(steps(run), &{&1["id"], &1["name"] || &1["id"]})
    waits = waits |> Enum.filter(&(&1.purpose == :outside)) |> Enum.sort_by(& &1.until, DateTime)
    told = waits |> Enum.group_by(& &1.outside_type, & &1.outside_key) |> told(site_id)

    for wait <- waits do
      %{text: nil, title: nil, path: nil, fix: nil}
      |> Map.merge(Map.get(told, wait.outside_key, %{}))
      |> Map.merge(%{
        id: wait.id,
        step: Map.get(names, wait.step_id, wait.step_id),
        for: wait.outside_for,
        until: wait.until
      })
    end
  end

  def outside(_run), do: []

  defp told(keys, site_id) do
    for {type, keys} <- keys,
        {:ok, module} <- [Plugins.fetch(:step_types, type)],
        function_exported?(module, :outside_told, 2),
        said <- module.outside_told(keys, site_id),
        into: %{},
        do: said
  end

  @doc "The open timer of a run that waits for its time (a delay), or nil."
  @spec timer(Run.t()) :: map() | nil
  def timer(%{waits: waits}) when is_list(waits),
    do: Enum.find(waits, &(&1.kind != :decision and not is_nil(&1.until)))

  def timer(_run), do: nil

  @doc """
  What holds a run that waits for room (`shown_state` `:budget`), or what a failed run was stopped
  by before its model was called (`MishkaAutomation.Spend.Gate.stopped?/1`), as `person` may read
  it: its `title`, `goes_on` (when the run goes on) and its `path`, where it is set. nil for any
  other run, and for someone who may not read budgets or providers: the panel then says it in
  general words. One query for a budget, two for a provider's cap, none for the budget of a group of
  the workflow (its `group` is the group's key, its `path` the group in the builder and `open` the
  words of its button) or for any other run.
  """
  @spec held_by(Run.t(), map()) ::
          %{
            required(:title) => String.t(),
            required(:goes_on) => String.t(),
            required(:path) => String.t(),
            optional(:group) => String.t(),
            optional(:open) => String.t()
          }
          | nil
  def held_by(%{shown_state: :budget, waits: waits} = run, person) when is_list(waits) do
    id = Enum.find_value(waits, &(&1.purpose == :budget && &1.held_by_id))
    opts = reads(run, person)

    one(Budget, id, opts) || one(ModelProvider, id, opts)
  end

  def held_by(%{shown_state: :fail, error: error, step_runs: step_runs} = run, person)
      when is_binary(error) and is_list(step_runs) do
    refused =
      Enum.find(step_runs, &(Gate.stopped?(&1) and String.contains?(error, &1.error)))

    case refused || refused_tries(run) do
      %{call_stopped_by: %{"group" => key}} = held -> group_of(run, held, key)
      %{call_stopped_by: %{} = by} -> holder_of(by, reads(run, person))
      %{} = held -> by_words(run, held, reads(run, person))
      nil -> nil
    end
  end

  def held_by(_run, _person), do: nil

  @doc """
  The name of the person who stopped `run`, or who archived its workflow, as `reader` may read it
  (`MishkaAutomation.People.by_id/2`), and `{:rejected, id, name}` of the one whose refusal of its last
  card stopped it; nil for any other run. One query for a stopped run, two for one no person
  stopped by hand, none for any other.
  """
  @spec stopped_by(Run.t(), map()) ::
          String.t() | {:rejected, String.t(), String.t() | nil} | nil
  def stopped_by(%{stopped_by_id: id}, reader) when is_binary(id),
    do: MishkaAutomation.People.by_id([id], reader)[id][:name]

  def stopped_by(%{state: :cancelled, id: id, site_id: site_id}, reader) do
    Wait
    |> Ash.Query.filter(run_id == ^id and kind == :decision and state == :answered)
    |> Ash.Query.select([:answered_by_id, :answer_kind, :decision])
    |> Ash.Query.sort(answered_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> rejected_by(reader)
  end

  def stopped_by(_run, _reader), do: nil

  defp rejected_by(
         %{answer_kind: :rejected, answered_by_id: "" <> id, decision: decision},
         reader
       ) do
    case Card.on_reject(decision) do
      {"stop", _to, _rule} ->
        {:rejected, id, MishkaAutomation.People.by_id([id], reader)[id][:name]}

      _goes_on ->
        nil
    end
  end

  defp rejected_by(_no_refusal, _reader), do: nil

  defp reads(%{site_id: site_id}, person), do: [actor: person, tenant: site_id]

  # A group with tries of its own ends its run by a made step that names only the group
  # (`MishkaAutomation.StepType.Caught`): what failed its last try is the step that failed in it
  # before, when that was a refusal.
  defp refused_tries(run) do
    group = Map.new(steps(run), &{&1["id"], &1["group"]})

    with [%{type: "caught", step_id: made} | before] <- run |> step_runs() |> Enum.reverse(),
         %{} = failed <-
           Enum.find(before, &(&1.state == :failed and group[&1.step_id] == group[made])),
         true <- Gate.stopped?(failed) do
      failed
    else
      _another_end -> nil
    end
  end

  # The group whose budget it was, one of those the stopped step carries.
  defp group_of(run, held, key),
    do: opened(run, Enum.find(group_budgets(run, held), &(&1["group"] == key)))

  # A row written before it kept what stopped its call: its sentence names it, read in its language.
  defp by_words(run, %{error: refusal} = held, opts) do
    named = Enum.find(group_budgets(run, held), &String.contains?(refusal, GroupCap.named(&1)))

    opened(run, named) ||
      refused_by(refusal, [run.workflow_id, run.workflow.project_id, run.started_by_id], opts)
  end

  defp group_budgets(run, %{step_id: step_id}),
    do: Enum.find_value(steps(run), [], &(&1["id"] == step_id && &1["group_budgets"])) || []

  defp opened(run, budget) do
    case budget do
      %{"group" => key} ->
        run
        |> opens(key)
        |> Map.merge(%{
          title: gettext("Stopped by {$budget}", budget: GroupCap.named(budget)),
          goes_on: gettext("The run ended here. A new run starts with the whole budget again."),
          group: key
        })

      nil ->
        nil
    end
  end

  # Where a run's own budget is set: the group's tab, or the workflow for the whole run's.
  defp opens(%{workflow_id: id}, key) do
    case GroupCap.run?(key) do
      true ->
        %{path: MishkaAutomationWeb.Routes.builder_path(id), open: gettext("Open the workflow")}

      false ->
        %{
          path: MishkaAutomationWeb.Routes.builder_path(id, group: key),
          open: gettext("Open the group's budget")
        }
    end
  end

  @doc """
  What stopped a model call before it was sent, from what the row of its step keeps
  (`t:MishkaAutomation.Spend.Gate.call_stopped_by/0`): the budget, opened on the limit of its own it says to
  raise, or the provider's cap, as `held_by/2` gives it. nil for any other, one that is gone and one
  the reader may not read. `opts` are the reads' `actor` and `tenant`. One query for a budget, two for a
  provider's cap.
  """
  @spec holder_of(Gate.call_stopped_by(), keyword()) ::
          %{title: String.t(), goes_on: String.t(), path: String.t()} | nil
  def holder_of(%{"id" => id} = by, opts) do
    case one(Budget, id, opts) do
      nil -> one(ModelProvider, id, opts)
      held -> on_field(held, id, field(by["field"]))
    end
  end

  def holder_of(_by, _opts), do: nil

  defp field("per_run"), do: :per_run
  defp field("per_loop"), do: :per_loop
  defp field(_none), do: nil

  @doc """
  As `holder_of/2`, for a call whose row keeps only its sentence `refusal`
  (`MishkaAutomation.Spend.Gate.refusal?/1`), written in the language it is read in: the budget of the
  site or of one of `counts` (a workflow, a project, a person), or the provider's own cap. One query for a
  budget, two for a provider's cap.
  """
  @spec refused_by(String.t(), [String.t() | nil], keyword()) ::
          %{title: String.t(), goes_on: String.t(), path: String.t()} | nil
  def refused_by(refusal, counts, opts) do
    over = Enum.reject(counts, &is_nil/1)

    # The refusal names what refused the call: of the budgets a call counts against, one has that name.
    budgets = Ash.Query.filter(Budget, scope == :site or scope_id in ^over)

    named_in(refusal, budgets, &Gate.named/1, opts) ||
      named_in(refusal, ModelProvider, &ProviderCap.named/1, opts)
  end

  defp named_in(refusal, query, named, opts) do
    with {:ok, rows} <- Ash.read(query, opts),
         %{} = row <- Enum.find(rows, &String.contains?(refusal, " " <> named.(&1))) do
      field = if(match?(%Budget{}, row), do: Gate.names_field(refusal))
      row |> holder() |> on_field(row.id, field)
    else
      _none -> nil
    end
  end

  # The link opens the budget on the field the refusal says to raise.
  defp on_field(held, _id, nil), do: held

  defp on_field(held, id, field),
    do: %{held | path: MishkaAutomationWeb.Routes.trust_path(budget: id, field: field)}

  defp one(resource, id, opts) do
    case Ash.get(resource, id, [error?: false] ++ opts) do
      {:ok, %{} = found} -> holder(found)
      _none -> nil
    end
  end

  defp holder(%Budget{} = budget),
    do: %{
      title: gettext("Held by {$budget}", budget: Gate.named(budget)),
      goes_on: goes_on(budget.period),
      path: MishkaAutomationWeb.Routes.trust_path(budget: budget.id)
    }

  defp holder(%ModelProvider{} = provider),
    do: %{
      title: gettext("Held by {$budget}", budget: ProviderCap.named(provider)),
      goes_on:
        gettext("The run keeps its place. It goes on when the cap is raised or the month ends."),
      path: MishkaAutomationWeb.Routes.provider_path(provider.slug, "limits", provider.site_id)
    }

  defp goes_on(:day),
    do: gettext("The run keeps its place. It goes on when the budget is raised or the day ends.")

  defp goes_on(:month),
    do:
      gettext("The run keeps its place. It goes on when the budget is raised or the month ends.")

  @doc "The address of the run's page, with the step and the tab of its record."
  @spec path(String.t(), map()) :: String.t()
  def path(run_id, params) do
    query =
      params
      |> Map.take(["step", "tab", "follow"])
      |> Enum.reject(fn {_name, value} -> value in [nil, ""] end)
      |> Enum.sort()

    case query do
      [] -> MishkaAutomationWeb.Routes.run_path(run_id)
      query -> MishkaAutomationWeb.Routes.run_path(run_id) <> "?" <> URI.encode_query(query)
    end
  end

  @doc "How many steps of the lane ran before `step`: the ones a run started again from it keeps."
  @spec done_before([map()], map()) :: non_neg_integer()
  def done_before(lane, step),
    do: Enum.count(lane, &(&1.position < step.position and &1.state in [:done, :kept]))

  @doc """
  What the waiting panel says about the run's open card for `person` (#57): whether they may answer
  it (`MishkaAutomation.Decisions.Audience.may?/2`, one query, as the answer itself is checked),
  whether it is an approval (Approve and Reject are offered on this page) or the card of a failed
  group (`recover?`, its three ways are; a question is answered on Decisions), and, for someone who
  may not answer, who can: the first two people, then "and n more"
  (`MishkaAutomation.Decisions.People.shown/1`).
  """
  @spec answer(Run.t(), map()) :: %{
          may?: boolean(),
          approval?: boolean(),
          recover?: boolean(),
          who: String.t() | nil
        }
  def answer(run, person) do
    case card(run) do
      nil -> %{may?: false, approval?: false, recover?: false, who: nil}
      card -> answer_of(card, person)
    end
  end

  defp answer_of(card, person) do
    may? = Audience.may?(card, person && person.id)

    %{
      may?: may?,
      approval?: (card.decision || %{})["kind"] == "approval",
      recover?: Recover.card?(card.decision),
      who: if(may?, do: nil, else: who(card, person))
    }
  end

  defp who(card, person) do
    names = card |> People.shown() |> Enum.map(&MishkaAutomation.People.shown(&1, person))

    case names do
      [] ->
        nil

      [one] ->
        gettext("{$name} can answer this", name: one)

      [one, two] ->
        gettext("{$one} or {$two} can answer this", one: one, two: two)

      [one, two | more] ->
        gettext("{$one}, {$two} and {$n} more can answer this",
          one: one,
          two: two,
          n: length(more)
        )
    end
  end
end
