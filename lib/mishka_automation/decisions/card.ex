# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Card do
  @moduledoc """
  What a decision card shows (#30, ADR 0007), kept in its wait's `decision` map: the step's own
  decision (`prompt`, `answered_by`, `form`, `expires_at`, `kind`) and what the Decisions page
  draws besides, each read from the run and its workflow's definition when the wait opens
  (`MishkaAutomation.Resources.Changes.PutCard`) unless the step type said it itself:

    * `subject`, `body`, `chips` and `look`: what it wants to do, from the step type, else the
      prompt;
    * `proof`: the evidence the card shows beside it, each a check's `text`, its `value` and its
      `tone` (`ok`, `warn` or `bad`);
    * `next`: what happens after an approval, each step (its `id` and name) with the word of its
      effect, up to the next step that asks a person;
    * `back_to`: the steps of the run before the card it may be sent back to;
    * `why`: one sentence from the workflow's level and the card's class;
    * `level_gate`: true on a card the level gate opened before a step (`MishkaAutomation.Engine.Walk`):
      it covers that step only, so `next` is the step itself and its kind is read from it;
    * `may_send_back`: whether the run may be sent back once more (`Engine.Walk.sent_back/2`
      against `loops.default`), so "Ask for changes" is offered only while it may;
    * `step_name`, `step_number`, `steps_total`, `workflow_id`, `workflow_name`, `project_name`
      and `run_number`: the from line, kept so a person who may answer the card but not read the
      workflow still reads where it comes from.

  Until AI steps exist no step type says the title, subject, body, chips, look or evidence of a
  card, so they are read once, here, from the run's input under `"card"` (`from_input/1`), the
  sample runs carrying them (`MishkaAutomation.Dev.SampleWorkflows`); a step type's own words win.

  The card's kind (`MishkaAutomation.CardClass`) and the effect of each step in `next` come from
  what the steps do (`MishkaAutomation.Trust.Gate.facts/2`): their step types' effect and risk
  class, made stricter by the step itself. `risk_class` is the first risk class among the steps
  after the card (or the step's own, on a card the level gate opened), which Trust counts the
  asks of.

  The columns the deck filters, sorts and counts on (`card_class`, `title`, `asked`, …) are the
  wait's own (`MishkaAutomation.Resources.Fragments.WaitCard`).
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Engine.Walk
  alias MishkaAutomation.Trust.Gate

  @max_next 12

  guardedstruct do
    field :kind, String.t(), derives: "validate(optional=[string, max_len=40])"
    field :prompt, String.t(), derives: "validate(optional=[string, max_len=2000])"
    field :answered_by, list(), default: []
    dynamic_field :form
    field :expires_at, any()
    field :title, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=160])"

    field :subject, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

    field :body, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=4000])"

    field :chips, list(),
      default: [],
      derives: "validate(list, max_len=8, each=[string, max_len=60])"

    sub_field :look, struct() do
      field :label, String.t(), enforce: true, derives: "validate(string, max_len=60)"
      field :title, String.t(), derives: "validate(optional=[string, max_len=160])"
      field :text, String.t(), derives: "validate(optional=[string, max_len=20000])"
      field :code, String.t(), derives: "validate(optional=[string, max_len=20000])"
    end

    sub_field :next, list(struct()), structs: true do
      field :id, String.t(), derives: "validate(optional=[string, max_len=40])"
      field :text, String.t(), enforce: true, derives: "validate(string, max_len=160)"

      field :effect, String.t(),
        derives: "validate(enum=String[public::outside::own::change::risky])"
    end

    sub_field :proof, list(struct()), structs: true do
      field :text, String.t(), enforce: true, derives: "validate(string, max_len=120)"
      field :value, String.t(), derives: "validate(optional=[string, max_len=80])"
      field :tone, String.t(), derives: "validate(enum=String[ok::warn::bad])"
    end

    sub_field :back_to, list(struct()), structs: true do
      field :id, String.t(), enforce: true, derives: "validate(string, max_len=40)"
      field :name, String.t(), enforce: true, derives: "validate(string, max_len=120)"
    end

    field :why, String.t(), derives: "validate(optional=[string, max_len=500])"
    field :risk, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"
    field :card_class, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :risk_class, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :step_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :step_number, integer(), derives: "validate(optional=[integer])"
    field :steps_total, integer(), derives: "validate(optional=[integer])"
    field :workflow_id, String.t(), derives: "validate(optional=[string, max_len=40])"
    field :workflow_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :project_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :run_number, integer(), derives: "validate(optional=[integer])"
    field :may_send_back, boolean(), default: false, derives: "validate(boolean)"
    field :level_gate, boolean(), default: false, derives: "validate(boolean)"
  end

  @doc """
  The card of the decision `decision` (as the step returned it) at step `step_id` of `definition`,
  for `run` (its workflow and project loaded). Answers the card map and its class.
  """
  @spec build(map(), struct(), String.t(), map()) :: {:ok, map(), String.t()} | {:error, term()}
  def build(decision, definition, step_id, run) do
    step = Enum.find(definition.steps, &(&1.id == step_id))
    gate? = Map.get(decision, :level_gate) == true or Map.get(decision, "level_gate") == true
    after_steps = covers(gate?, step, definition, step_id)
    given = Map.new(decision, fn {key, value} -> {to_string(key), value} end)
    input = from_input(run)
    class = class_of(step, after_steps, given["card_class"])

    card =
      definition
      |> read(step, step_id, after_steps, run)
      |> Map.put("subject", given["prompt"])
      |> Map.put("why", why(gate?, class, run.level_at_start || 2))
      |> Map.merge(input)
      |> Map.merge(Map.reject(given, fn {_key, value} -> is_nil(value) end))
      |> Map.merge(%{
        "card_class" => class,
        "title" => title(given, input, step),
        "risk_class" => given["risk_class"] || risk_class(after_steps)
      })

    case builder(card) do
      {:ok, built} -> {:ok, MishkaAutomation.Shapes.to_data(built), class}
      {:error, errors} -> {:error, errors}
    end
  end

  @input_keys ["title", "subject", "body", "chips", "look", "proof", "risk"]

  # TODO: read the title, subject, body, chips, look, evidence and risk from the step type (an AI step's output) once AI steps exist; until then the sample runs carry them in their input under "card"
  defp from_input(%{input: %{"card" => %{} = card}}),
    do: card |> Map.take(@input_keys) |> Map.reject(fn {_key, value} -> is_nil(value) end)

  defp from_input(_run), do: %{}

  defp class_of(step, after_steps, named) do
    facts = %{
      step: step && %{type: step.type},
      type: info(step),
      after: Enum.map(after_steps, &elem(&1, 1))
    }

    CardClass.classify(facts, named)
  end

  # What the card reads from the definition and the run, before the step's own words.
  defp read(definition, step, step_id, after_steps, run) do
    done = Map.keys(get_in(run.data || %{}, ["steps"]) || %{})
    project = run.workflow.project

    %{
      "next" => Enum.map(after_steps, &next_item/1),
      "back_to" => back_to(definition, step_id, done),
      "may_send_back" => match?({:ok, _round}, Walk.sent_back(run, run.data || %{})),
      "step_name" => step && step.name,
      "step_number" => step_number(definition, step_id),
      "steps_total" => length(definition.steps),
      "workflow_id" => run.workflow_id,
      "workflow_name" => run.workflow.name,
      "project_name" => project && project.name,
      "run_number" => run.number
    }
  end

  defp title(%{"title" => title}, _input, _step) when is_binary(title) and title != "", do: title
  defp title(_given, %{"title" => title}, _step) when is_binary(title) and title != "", do: title
  defp title(_given, _input, %{name: name}) when is_binary(name), do: name

  defp title(%{"prompt" => prompt}, _input, _step) when is_binary(prompt),
    do: String.slice(prompt, 0, 160)

  defp title(_given, _input, _step), do: gettext("A decision")

  defp info(nil), do: nil

  defp info(%{type: type} = step) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        module.info()
        |> Map.from_struct()
        |> Map.merge(Gate.facts(step, MishkaAutomation.Plugins.values(module)))

      :error ->
        nil
    end
  end

  defp risk_class(after_steps),
    do: Enum.find_value(after_steps, fn {_step, type} -> type.risk_class end)

  # What an approval covers: the steps after it; a card the level gate opened covers its own step.
  defp covers(false, _step, definition, step_id), do: next_steps(definition, step_id)

  defp covers(true, step, _definition, _step_id) do
    case info(step) do
      nil -> []
      type -> [{step, type}]
    end
  end

  # The steps after `step_id`, in the order a run reaches them, up to the next one that asks a
  # person (not included), each with its type's info.
  defp next_steps(definition, step_id) do
    by_id = Map.new(definition.steps, &{&1.id, &1})
    walk(definition.edges, by_id, [step_id], MapSet.new([step_id]), [])
  end

  defp walk(_edges, _by_id, [], _seen, found), do: Enum.reverse(found)

  defp walk(_edges, _by_id, _queue, _seen, found) when length(found) >= @max_next,
    do: Enum.reverse(found)

  defp walk(edges, by_id, [id | queue], seen, found) do
    targets =
      for %{from: ^id, to: to} <- edges,
          not MapSet.member?(seen, to),
          Map.has_key?(by_id, to),
          do: to

    {kept, seen, found} =
      Enum.reduce(Enum.uniq(targets), {[], seen, found}, fn to, {kept, seen, found} ->
        step = Map.fetch!(by_id, to)
        type = info(step)

        case type do
          %{kind: :human} -> {kept, MapSet.put(seen, to), found}
          nil -> {kept, MapSet.put(seen, to), found}
          type -> {kept ++ [to], MapSet.put(seen, to), [{step, type} | found]}
        end
      end)

    walk(edges, by_id, queue ++ kept, seen, found)
  end

  defp next_item({step, type}),
    do: %{"id" => step.id, "text" => step.name, "effect" => effect_word(type)}

  defp effect_word(%{risk_class: class}) when is_binary(class), do: "risky"
  defp effect_word(%{publishes: true}), do: "public"
  defp effect_word(%{effect: :permanent}), do: "risky"
  defp effect_word(%{effect: :outside}), do: "outside"
  defp effect_word(%{effect: :undoable}), do: "change"
  defp effect_word(_type), do: "own"

  # The steps the run already went through that lead to the card, nearest first, not a person's.
  defp back_to(definition, step_id, done) do
    done = MapSet.new(done)
    by_id = Map.new(definition.steps, &{&1.id, &1})

    definition.edges
    |> ancestors([step_id], MapSet.new([step_id]), [])
    |> Enum.filter(&MapSet.member?(done, &1))
    |> Enum.map(&Map.get(by_id, &1))
    |> Enum.reject(&(is_nil(&1) or match?(%{kind: :human}, info(&1))))
    |> Enum.map(&%{"id" => &1.id, "name" => &1.name})
  end

  defp ancestors(_edges, [], _seen, found), do: found

  defp ancestors(edges, [id | queue], seen, found) do
    sources = for %{from: from, to: ^id} <- edges, not MapSet.member?(seen, from), do: from
    sources = Enum.uniq(sources)
    ancestors(edges, queue ++ sources, Enum.into(sources, seen), found ++ sources)
  end

  defp step_number(definition, step_id) do
    case Enum.find_index(definition.steps, &(&1.id == step_id)) do
      nil -> nil
      index -> index + 1
    end
  end

  defp why(true, _class, level) do
    gettext(
      "This workflow is at level %{level}, and at this level this step waits for a person before it runs.",
      level: level
    )
  end

  defp why(false, class, level) do
    gettext("This workflow is at level %{level}.", level: level) <> " " <> reason(class)
  end

  defp reason("pub"), do: gettext("Publishing is a public change, so a person decides.")
  defp reason("risk"), do: gettext("What follows cannot be taken back. It asks at every level.")
  defp reason("ask"), do: gettext("It needs an answer only a person can give.")
  defp reason(_out), do: gettext("What follows reaches outside the site, so a person decides.")
end
