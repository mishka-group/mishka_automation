# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Marks do
  @moduledoc """
  The suite "Checks and judges" (`judge.marks`, a `MishkaAutomation.Evals.Subject`, #333): the answers the
  site's own people marked, read again by the judge. What comes out is how far the judge may be trusted
  (`MishkaAutomation.Evals.Record`), and until that is enough its word counts nowhere.

  Its examples come from `MishkaAutomation.AI.Evals.Source.Marked`, one for each marked answer and rule.
  An example holds the answer itself, cleaned of private details as every example of a run is, so nothing
  is run again: only the judge is asked. An answer the same judge read before keeps its verdict.

  Marked answers are of any workflow of the site, whoever may open it, so the suite is read by those who
  hold all of Automation; the counts alone are shown beside the judge.
  """

  use MishkaAutomation.Evals.Subject,
    key: "judge.marks",
    label: "Checks and judges",
    summary: "The judge reads the answers your people marked, and must say what they said.",
    part: :checks,
    work: "answers",
    changes: "marked answers",
    repeatable: true,
    seconds: 120,
    readers: ["admin:dashboard:automation:*", "admin:api:automation:*"]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Judge.Bench
  alias MishkaAutomationWeb.Routes

  @impl true
  def suite,
    do: %{
      name: gettext("Checks and judges"),
      proves: gettext("The judge says of an answer what your own people said.")
    }

  @impl true
  def prepare(suite, _asked) do
    case Bench.of(suite.site_id) do
      %{judges: [], why: why} ->
        {:error, why}

      %{judges: judges} ->
        models = Enum.map(judges, & &1.model.model_id)

        {:ok,
         %{
           state: nil,
           version: "judge.marks",
           model: models |> List.first() |> String.slice(0, 200),
           about: %{models: models}
         }}
    end
  end

  @impl true
  def rehearsed(_suite, _asked), do: {:ok, nil}

  @impl true
  def worst(_example, _state), do: Decimal.new(0)

  @impl true
  def outcome(%{input: input}, _state),
    do: {:ok, %{data: Map.take(input, ["start", "steps"]), cost: nil}}

  @impl true
  def input(%{"steps" => %{}} = input, _context), do: {:ok, input}
  def input(_input, _context), do: {:error, gettext("It takes an answer a person marked.")}

  @impl true
  def asks(%{"of" => of}) when is_binary(of), do: of
  def asks(_input), do: gettext("An answer a person marked")

  @impl true
  def reason("judge"), do: gettext("The judge changed")
  def reason(_why), do: nil

  @impl true
  def remedy(%{site_id: site_id}) do
    if Bench.of(site_id).judges == [],
      do: %{label: gettext("Set a judge"), path: Routes.settings_path("models")}
  end
end
