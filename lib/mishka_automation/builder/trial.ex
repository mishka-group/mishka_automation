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
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{Plugins, Run, Scope, Wait}
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Template.Page.Try
  alias MishkaAutomation.Tools.{Rights, Use}
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Readable

  @most_letters 400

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
