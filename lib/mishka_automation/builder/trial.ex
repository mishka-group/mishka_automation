# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Trial do
  @moduledoc """
  One try of a workflow's draft in the sandbox for an agent (`workflows.try`,
  `MishkaAutomation.Builder.Agent`), as the person it acts for: it starts the run, waits for its end
  (`MishkaAutomation.Run.Answer.wait/4`, at most `MishkaAutomation.Run.Answer.most/0`) and tells each
  step of the start's own line in the sandbox's words, read from the run and never from a model.

  | `state` of a step | What it did |
  |---|---|
  | `done` | it ran |
  | `written` | an outside action, written down and not done |
  | `answered` | a person's step, answered by the sandbox |
  | `not_well` | it ran and went the way its type counts as not well, as a check of an address that is down |
  | `failed` | it failed; `detail` says why |
  | `waits` | it runs, or waits for a time |
  | `skipped` | the run did not reach it |

  A step that fails and would be run again later ends the wait: what is told is its first attempt, with
  `state` `failed`, while the run goes on in the sandbox by its own rule.

  It is always the sandbox (`MishkaAutomation.Engine.Sandbox`). A draft with an outside step or an AI
  step its author set to "Run it for real" is refused: what that spends or sends is a person's press.
  A try costs one start, the wait's two reads and one read of the steps, with a read more while the run waits.

  ## Each way once

  The builder tries a draft the assistant left by itself (`each_way/3`,
  `MishkaAutomation.Resources.Actions.TryAnswer`): one run for each way the draft names out of its first
  step that decides (`ways/1`), that step answered so, and one run for a draft with none. At most
  three runs, one after another, with an input made as the "Try the draft" window makes it. What it tells is
  `%{"ways" => [...]}`, each a try with the `way` it took, or `%{"why_not" => sentence}` for a draft that
  cannot be tried without a person.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Builder.TryInput
  alias MishkaAutomation.{Plugins, Run, Scope, StepType, Wait}
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Template.Page.Try
  alias MishkaAutomation.Tools.{Rights, Use}
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.{Draft, Readable}

  @most_letters 400
  @most_ways 3

  @typedoc "What a try did, with text keys, as an answer of the assistant keeps it."
  @type t :: %{String.t() => term()}

  @doc """
  Tries the draft of `workflow` as `person`, started with an `input` and, for a fix of a changed answer,
  the `stand_ins` of the run that asked (`MishkaAutomation.Builder.AnswerFix.replay/2`); `context` is the
  call's own, so the run says that an agent started it. The error is `Ash`'s, or a sentence.
  """
  @spec run(Workflow.t(), map(), map(), map()) :: {:ok, t()} | {:error, term()}
  def run(workflow, started, person, context) do
    params = Map.merge(started, %{workflow_id: workflow.id, sandbox: true, draft: true})

    with :ok <- nothing_real(Readable.of(workflow)),
         {:ok, run} <-
           Scope.create(Run, :start, params, person, workflow.site_id, context: context),
         {:ok, _word} <- Answer.wait(workflow.site_id, run.id, Answer.most(), :ended) do
      {:ok, told(run, workflow.site_id, person)}
    end
  end

  @doc "Tries the draft of `workflow` as `person`, each of its `ways/1` once (see the moduledoc)."
  @spec each_way(Workflow.t(), map(), map()) :: t()
  def each_way(workflow, person, context) do
    draft = Readable.of(workflow)

    with :ok <- begins_by_itself(draft),
         {:ok, tries} <- draft |> ways() |> tried(workflow, draft, person, context) do
      %{"ways" => tries}
    else
      {:error, sentence} when is_binary(sentence) -> %{"why_not" => sentence}
      {:error, _refused} -> %{"why_not" => not_tried()}
    end
  end

  defp tried(ways, workflow, draft, person, context) do
    input = example(workflow, draft, person)

    Enum.reduce_while(ways, {:ok, []}, fn way, {:ok, tries} ->
      case run(workflow, %{input: input, stand_ins: way.stand_ins}, person, context) do
        {:ok, trial} -> {:cont, {:ok, tries ++ [Map.merge(trial, told_way(way))]}}
        {:error, why} -> {:halt, {:error, why}}
      end
    end)
  end

  defp told_way(%{step: nil}), do: %{}
  defp told_way(%{step: step, way: way}), do: %{"way" => way, "decides" => step}

  defp example(workflow, draft, person) do
    who = %{site_id: workflow.site_id, actor: person, workflow_id: workflow.id}

    case TryInput.fill(draft, draft["inputs"], who).input_given do
      none when none == %{} -> %{"message" => "Hello"}
      given -> given
    end
  end

  @doc """
  The ways a run of `draft` may go out of its first step with outcomes to choose from, in the order of its
  type: each good one a pipe takes or the step may end on, with the stand-in that takes it. One way with no
  `step` for a draft that never branches so.
  """
  @spec ways(map()) :: [%{step: String.t() | nil, way: String.t() | nil, stand_ins: map()}]
  def ways(draft) do
    case Draft.definition(draft) do
      {:ok, definition} ->
        definition.steps
        |> Enum.find_value(&ways_of(&1, draft))
        |> Kernel.||([%{step: nil, way: nil, stand_ins: %{}}])

      {:error, _refused} ->
        []
    end
  end

  defp ways_of(%{id: id} = step, draft) do
    with {:ok, module} <- Plugins.fetch(:step_types, step.type),
         info = Plugins.values(module),
         true <- info.kind != :human,
         [_one, _two | _more] = ways <-
           StepType.outcomes(module, step.settings) -- StepType.failures(info),
         [_first | _rest] = named <- Enum.filter(ways, &(&1 in named(id, draft))) do
      for way <- Enum.take(named, @most_ways) do
        answer = %{"outcome" => way, "output" => sample(module, step.settings, hd(ways), way)}
        %{step: id, way: way, stand_ins: %{id => answer}}
      end
    else
      _one_way -> nil
    end
  end

  # What a draft says of the step's outcomes: a pipe out of its group takes it, or a run may end on it.
  defp named(id, draft) do
    case Enum.find(draft["steps"] || [], &(&1["id"] == id)) do
      %{"group" => group} = step ->
        on = for %{"from" => ^group, "on" => on} <- draft["pipes"] || [], do: on
        on ++ (step["ends_on"] || [])

      _made_by_the_compiler ->
        []
    end
  end

  # The type's own sample answer, which repeats its first outcome where it holds the outcome, as a label does.
  defp sample(module, settings, first, way) do
    case function_exported?(module, :sample, 2) do
      true ->
        settings
        |> module.sample(%{})
        |> Map.new(fn
          {name, ^first} -> {name, way}
          kept -> kept
        end)

      false ->
        %{}
    end
  end

  # A start that answers an event while it happens belongs to whoever saves the record.
  defp begins_by_itself(draft) do
    case draft |> Draft.starts() |> Enum.find(&holds_up?(&1.trigger)) do
      nil ->
        :ok

      _start ->
        {:error,
         plain(
           "default",
           gettext_noop("It answers while a record is being saved, so only a person tries it."),
           []
         )}
    end
  end

  defp holds_up?(%{"type" => "event", "settings" => %{"event" => "" <> key}}),
    do: Events.answering?(key)

  defp holds_up?(_trigger), do: false

  defp not_tried,
    do: plain("default", gettext_noop("It could not be tried. Try it from the top bar."), [])

  defp told(%{id: id}, site_id, person) do
    run = Ash.get!(Run, id, action: :engine_read, tenant: site_id, authorize?: false)
    did = Try.step_runs(run, tenant: site_id, authorize?: false)
    found = Enum.map(steps(run), &{&1, did |> Map.get(&1["id"], []) |> List.last()})
    lacking = run |> steps() |> lacking(person, site_id)
    failed? = run.state == :waiting and tries_again?(id, site_id)
    ended? = failed? or Try.ended?(run)

    %{
      "run_id" => run.id,
      "number" => run.number,
      "state" => if(failed?, do: "failed", else: to_string(run.state)),
      "error" => cut(run.error),
      "steps" => Enum.map(found, &step(&1, ended?, lacking))
    }
  end

  # The sandbox writes a call down and asks nobody's rights, so a try that ends well would hide a tool
  # the person may not use, where a real run stops.
  defp lacking(steps, person, site_id),
    do:
      steps
      |> Enum.map(&Use.tool_of/1)
      |> Enum.reject(&is_nil/1)
      |> Rights.lacking(person, site_id)

  defp tries_again?(run_id, site_id) do
    Wait
    |> Ash.Query.filter(run_id == ^run_id and state == :open and purpose == :retry)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  # The steps of the start's line, as the run copied them.
  defp steps(%{definition: %{"steps" => steps}}) when is_list(steps), do: steps
  defp steps(_run), do: []

  defp step({%{"id" => id} = step, last}, ended?, lacking) do
    # A model may read what is told here, so a person its card asks goes unnamed.
    found = Try.found(last, step["settings"] || %{}, ended?, %{})

    %{
      "step" => id,
      "name" => step["name"] || id,
      "state" => state(found.status),
      "detail" => cut(lacking[Use.tool_of(step)] || found.error || found.detail)
    }
  end

  defp state(status) when status in [:waits, :running], do: "waits"
  defp state(status), do: to_string(status)

  defp cut(nil), do: nil
  defp cut(text), do: String.slice(text, 0, @most_letters)

  defp nothing_real(%{"steps" => steps}) when is_list(steps) do
    case Enum.find(steps, &real?/1) do
      nil -> :ok
      step -> {:error, for_real(step["name"] || step["id"])}
    end
  end

  defp nothing_real(_no_steps), do: :ok

  defp real?(%{"type" => type, "sandbox" => %{"mode" => "run"}}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> spends_or_reaches?(Plugins.values(module))
      _gone -> false
    end
  end

  defp real?(_step), do: false

  defp spends_or_reaches?(%{kind: kind, effect: effect}), do: kind == :ai or effect != :none

  defp for_real(name),
    do:
      plain(
        "default",
        gettext_noop(
          ~s("{$step}" is set to run for real in the sandbox, so a person starts this try: press Try in the sandbox at the top.)
        ),
        step: name
      )
end
