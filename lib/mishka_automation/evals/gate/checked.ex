# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate.Checked do
  @moduledoc """
  Says that a publish was not checked (`publish.checked`, #332) when its examples cannot tell: some gave
  no result, some did not run since the cap was reached, or fewer than six of them could be put beside
  the live version. A first version has nothing beside it: its examples only have to answer.
  """

  use MishkaAutomation.Evals.Gate,
    key: "publish.checked",
    label: "It was checked",
    summary: "A publish asks a person when its examples could not tell.",
    subjects: ["workflow.steps"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.{Month, Publish}

  @impl true
  def decide(%{why: why, report: %{"publish" => %{"compared" => compared}}} = run)
      when is_tried(why) do
    [no_result(run), capped(run), few(run, compared)]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> {:open, ""}
      said -> {:not_checked, Enum.join(said, " ")}
    end
  end

  def decide(_run), do: :not_mine

  defp no_result(%{no_result: 0}), do: nil

  defp no_result(%{no_result: count, cases: cases, report: %{"publish" => kept}}) do
    [
      plain("default", gettext_noop("{$count} of {$cases} examples gave no result."),
        count: count,
        cases: cases
      )
      | why(kept["unanswered"])
    ]
    |> Enum.join(" ")
  end

  # The reason most of them share.
  defp why([_first | _rest] = unanswered) do
    unanswered
    |> Enum.frequencies_by(& &1["said"])
    |> Enum.max_by(&elem(&1, 1))
    |> elem(0)
    |> List.wrap()
  end

  defp why(_none), do: []

  defp capped(%{left_out: 0}), do: nil

  defp capped(%{left_out: left, about: %{"month" => limit}}),
    do:
      plain("default", gettext_noop("{$count} did not run."), count: left) <>
        " " <> Month.sentence(limit)

  defp capped(%{left_out: left}),
    do:
      plain("default", gettext_noop("{$count} did not run: the cap of a run was reached."),
        count: left
      )

  defp few(%{against_id: nil}, _compared), do: nil
  defp few(run, compared), do: if(compared < Publish.least(), do: too_few(run, compared))

  defp too_few(%{cases: cases, passing: cases}, _compared) when cases > 0,
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{Its one example passes, but it takes {$least} to tell whether the new version got worse.}}\n* {{All {$count} of its examples pass, but it takes {$least} to tell whether the new version got worse.}}"
        ),
        count: cases,
        least: Publish.least()
      ) <> missing(cases)

  defp too_few(%{cases: cases}, compared),
    do:
      plain(
        "default",
        gettext_noop("Only {$count} could be compared, and it takes {$least} to tell."),
        count: compared,
        least: Publish.least()
      ) <> missing(cases)

  # What there is to do about it: nothing to add when there are examples enough and some gave no result.
  defp missing(cases) do
    case Publish.least() - cases do
      more when more > 0 ->
        " " <>
          plain(
            "default",
            gettext_noop(
              ".input {$count :number}\n.match $count\none {{Add one more example.}}\n* {{Add {$count} more examples.}}"
            ),
            count: more
          )

      _enough ->
        ""
    end
  end
end
