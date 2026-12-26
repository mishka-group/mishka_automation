# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Answering do
  @moduledoc """
  What a workflow that answers a CMS event may hold (`MishkaAutomation.Triggers.Answer`, #146): the
  one place that says it, for the builder's Audit, a publish and the Triggers tab alike.

  An action waits for the workflow inside its own transaction, so on the line of an answering start:

  | Rule | When |
  |---|---|
  | `answer_durable` | the workflow does not run in memory: a durable run is a row and a job, which begin only after the action is done |
  | `answer_time` | the trigger waits longer than the site lets an action wait |
  | `answer_waits` | a step that waits: a Wait, a person, a coding agent, a workflow of its own |
  | `answer_changes` | a step that does more than read: what the action is about to write is locked, so a step that writes it would wait for the action, which waits for the step |
  | `answer_web` | a step whose own wait is longer than the action's |
  | `answer_none` | a step the run may end at with no "Answer the caller" on the way |
  | `answer_says` | an "Answer the caller" that does not hand out what the event asks for (`MishkaAutomation.Triggers.Answer.Shape.needed/1`) |
  | `answer_twice` | another live workflow of the site answers the same event already |
  | `answer_slow` | a step that asks a model, which often takes longer than the action waits: a warning, never a refusal |

  A step that waits for a card or does not run in memory at all is named by
  `MishkaAutomation.Memory.Plan.findings/3` too, which a memory workflow is held to as well.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.{PipeKind, Plugins, StepType, Trigger}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Triggers.Answer.Shape
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Called, Definition}
  alias MishkaAutomation.Workflow.Trigger, as: Start

  @engine %{private: %{ash_oban?: true}}
  @waits ~w(delay flow.subflow)
  @waiting_kinds [:human, :agent]
  @answer "flow.answer"

  @typedoc "What keeps a workflow from answering, and where: a step's id, or a start's key."
  @type finding :: %{
          required(:rule) => String.t(),
          required(:message) => String.t(),
          required(:level) => :error | :warning,
          optional(:step) => String.t(),
          optional(:trigger) => String.t()
        }

  @typedoc "An answering start: its key, its event and how long its action waits, nil for the site's own."
  @type start :: {String.t() | nil, String.t(), pos_integer() | nil}

  @doc """
  The answering starts among `triggers`, built or as a draft stores them, where the first is the main
  start and has no key yet; one that does not build is left out.
  """
  @spec starts([Start.t() | map()]) :: [start()]
  def starts(triggers) do
    for {{:ok, %{type: "event", settings: %{delivery: "answer"} = settings} = start}, n} <-
          triggers |> Enum.map(&built/1) |> Enum.with_index(),
        do: {key(start, n), settings.event, settings.timeout_ms}
  end

  defp key(_main, 0), do: Start.main_key()
  defp key(%{key: key}, _n), do: key

  defp built(%Start{} = start), do: {:ok, start}
  defp built(raw), do: Start.build(raw)

  @doc """
  The findings that read the answering `starts` alone, of a workflow in `run_mode`: what a draft that
  does not build can still be told, since every other rule follows the built line from step to step.
  """
  @spec start_findings([start()], String.t(), String.t() | nil) :: [finding()]
  def start_findings(starts, run_mode, site_id) do
    longest = Defaults.answer_max_ms(site_id)

    Enum.flat_map(starts, fn {key, _event, timeout_ms} ->
      durable(run_mode, key) ++ time(timeout_ms, longest, key)
    end)
  end

  @doc """
  Every finding of the answering starts of `definition` on `site_id`, and of `extra`, the settings
  of answering triggers added beside the builder's, which begin where the main start does. No query.
  """
  @spec findings(Definition.t(), String.t() | nil, [map()]) :: [finding()]
  def findings(%Definition{} = definition, site_id, extra \\ []) do
    added = for settings <- extra, do: {nil, settings["event"], settings["timeout_ms"]}

    (starts(definition.triggers) ++ added)
    |> Enum.flat_map(&start(&1, definition, site_id))
    |> once()
  end

  @doc "`findings`, those of the same rule about the same step or start told once."
  @spec once([finding()]) :: [finding()]
  def once(findings), do: Enum.uniq_by(findings, &{&1.rule, &1[:step] || &1[:trigger]})

  @doc "The findings of `findings/3` of each answering start of `definition` by itself."
  @spec by_start(Definition.t(), String.t() | nil) :: [{start(), [finding()]}]
  def by_start(%Definition{} = definition, site_id),
    do: for(start <- starts(definition.triggers), do: {start, start(start, definition, site_id)})

  @doc "The `answer_waits` and `answer_changes` findings of a draft's stored `steps`, for one that does not build yet."
  @spec held([map()], String.t() | nil) :: [finding()]
  def held(steps, site_id) do
    for %{"id" => id, "type" => type} = step <- steps,
        found <- held(id, type, Gate.of(step, site_id)),
        do: found
  end

  @doc """
  Whether a step of the type `type` waits, however it is set up: for a time, a person, a coding agent
  or a workflow of its own. No action can wait with it, and a run in memory cannot either.
  """
  @spec waits?(String.t() | nil) :: boolean()
  def waits?(type) when type in @waits, do: true

  def waits?(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind in @waiting_kinds
      :error -> false
    end
  end

  @doc "The findings of `findings/3` that refuse a publish."
  @spec refusals([finding()]) :: [finding()]
  def refusals(findings), do: Enum.filter(findings, &(&1.level == :error))

  defp start({key, event, timeout_ms} = start, definition, site_id) do
    longest = Defaults.answer_max_ms(site_id)
    wait = min(timeout_ms || Defaults.answer_ms(nil, site_id), longest)
    line = Definition.line(definition, key)
    steps = Enum.filter(definition.steps, &MapSet.member?(line, &1.id))

    start_findings([start], definition.limits.run_mode, site_id) ++
      Enum.flat_map(steps, &step(&1, wait, site_id)) ++
      says(steps, Events.answer(event)) ++
      silent(definition, key)
  end

  defp durable("memory", _key), do: []

  defp durable(_run_mode, key) do
    [
      error(
        "answer_durable",
        %{trigger: key},
        gettext(
          "The action waits for the answer, and a durable run, which writes every step down, begins only after it is done: switch this workflow to memory on its Settings tab, where it runs at once and writes nothing down."
        )
      )
    ]
  end

  defp time(asked, longest, key) when is_integer(asked) and asked > longest,
    do: [
      error(
        "answer_time",
        %{trigger: key},
        gettext(
          "This site lets an action wait at most {$ms} ms for a workflow's answer.",
          ms: longest
        )
      )
    ]

  defp time(_asked, _longest, _key), do: []

  defp step(step, wait, site_id) do
    case held(step.id, step.type, Gate.of(step, site_id)) do
      [] -> web(step, wait) ++ slow(step)
      found -> found
    end
  end

  defp held(id, type, facts) do
    cond do
      waits?(type) or facts.kind == :human -> [waits(id)]
      reads?(facts) -> []
      true -> [changes(id)]
    end
  end

  defp reads?(%{risk_class: class}) when is_binary(class), do: false
  defp reads?(facts), do: Gate.kind(facts) in [nil, "read"]

  defp waits(id),
    do:
      error(
        "answer_waits",
        %{step: id},
        gettext(
          "It waits, and a person's action would wait with it: take it out, or answer from another workflow."
        )
      )

  defp changes(id),
    do:
      error(
        "answer_changes",
        %{step: id},
        gettext(
          "It changes something, and the action it answers is not done yet: only a step that reads may be here. Change things in a workflow that starts after the event."
        )
      )

  defp web(%{settings: %{timeout_ms: own}} = step, wait) when is_integer(own) and own > wait,
    do: [
      error(
        "answer_web",
        %{step: step.id},
        gettext(
          "It may take {$own} ms, and the action waits {$wait} ms in all: give it less.",
          own: own,
          wait: wait
        )
      )
    ]

  defp web(_step, _wait), do: []

  defp slow(step) do
    case step.type in Provide.step_types() do
      true ->
        [
          %{
            rule: "answer_slow",
            level: :warning,
            step: step.id,
            message:
              gettext(
                "A model often needs longer than the action waits. Then what its trigger says for no answer happens."
              )
          }
        ]

      false ->
        []
    end
  end

  defp says(_steps, nil), do: []

  defp says(steps, answer) do
    needed = Shape.needed(answer)

    for %{type: type, settings: %{values: values}} = step <- steps,
        type == @answer,
        missing = needed -- Enum.map(Map.keys(values || %{}), &to_string/1),
        missing != [] do
      error("answer_says", %{step: step.id}, says_message(answer, missing))
    end
  end

  defp says_message(:changeset, _missing),
    do:
      gettext(
        "It does not say yes or no: hand out allow (yes or no), and for a no the sentence the person reads as reason."
      )

  defp says_message(_value, missing),
    do: gettext("The event asks for {$names}: hand it out.", names: Enum.join(missing, ", "))

  # A step the run may end at before any Answer step was done, on an outcome that is not a failure:
  # a failure is a run that did not answer, which the trigger's fallback is for.
  defp silent(definition, key) do
    case Definition.start(definition, key) do
      nil -> []
      entry -> definition |> before_answer([entry.id], []) |> ends(definition)
    end
  end

  defp before_answer(_definition, [], seen), do: seen

  defp before_answer(definition, [id | rest], seen) do
    step = Enum.find(definition.steps, &(&1.id == id))

    case id in seen or is_nil(step) or step.type == @answer do
      true ->
        before_answer(definition, rest, seen)

      false ->
        next =
          for %{from: ^id} = edge <- definition.edges,
              to <- [edge.to, edge.exhausted_to],
              is_binary(to),
              do: to

        before_answer(definition, next ++ rest, [id | seen])
    end
  end

  defp ends(ids, definition) do
    for step <- definition.steps,
        step.id in ids,
        {:ok, module} <- [Plugins.fetch(:step_types, step.type)],
        [_one | _more] = outcomes <- [unanswered(step, module, definition.edges)] do
      error(
        "answer_none",
        %{step: step.id},
        gettext(
          "When {$endings}, the run ends with no answer: put Answer the caller on that path.",
          endings: PipeKind.endings(outcomes)
        )
      )
    end
  end

  defp unanswered(step, module, edges) do
    own = Enum.filter(edges, &(&1.from == step.id))
    capped = for edge <- own, edge.ends_at_cap == true, do: edge.on
    good = StepType.outcomes(module, step.settings) -- StepType.failures(Plugins.values(module))
    Enum.uniq((good -- Enum.map(own, & &1.on)) ++ capped)
  end

  defp error(rule, at, message),
    do:
      at
      |> Map.reject(&is_nil(elem(&1, 1)))
      |> Map.merge(%{rule: rule, level: :error, message: message})

  @doc """
  The answering triggers of `site_id` that are switched on: those of every live workflow, and those
  of the workflow `workflow_id` whatever its state, nil for one not saved yet. One query.
  """
  @spec triggers(String.t(), String.t() | nil) :: [Trigger.t()]
  def triggers(site_id, workflow_id) do
    Trigger
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(
      type == "event" and on == true and is_nil(removed_at) and
        fragment("? ->> 'delivery'", settings) == "answer"
    )
    |> of_live(workflow_id)
    |> Ash.read!(tenant: site_id, context: @engine, authorize?: false)
  end

  defp of_live(query, nil), do: Ash.Query.filter(query, workflow.state == :active)

  defp of_live(query, id),
    do: Ash.Query.filter(query, workflow_id == ^id or workflow.state == :active)

  @doc """
  One `answer_twice` finding for each of `events` a trigger of `triggers` (`triggers/2`) of another
  workflow than `workflow_id` answers already. It names that workflow when `viewer` may see it: one
  query for each finding, none without one.
  """
  @spec twice([String.t()], [Trigger.t()], String.t() | nil, map() | nil) :: [finding()]
  def twice(events, triggers, workflow_id, viewer) do
    others =
      for %{workflow_id: id} = trigger <- triggers,
          id != workflow_id,
          event <- Events.covers(trigger.settings["event"]),
          into: %{},
          do: {event, trigger}

    for event <- events,
        other = Enum.find_value(Events.covers(event), &others[&1]),
        uniq: true do
      names = Called.names([other.workflow_id], other.site_id, viewer)
      error("answer_twice", %{}, taken(names[other.workflow_id]))
    end
  end

  defp taken(nil),
    do:
      gettext(
        "Another workflow already answers this event, one of a project you do not see. Ask an admin of the site to pause it, or to take its trigger off."
      )

  defp taken(name),
    do:
      gettext(
        "Another workflow already answers this event: {$name}. Pause it, or take its trigger off first.",
        name: name
      )

  @doc "The answering events among the starts of `definition`."
  @spec events(Definition.t()) :: [String.t()]
  def events(%Definition{triggers: triggers}),
    do: for({_key, event, _timeout_ms} <- starts(triggers), do: event)
end
