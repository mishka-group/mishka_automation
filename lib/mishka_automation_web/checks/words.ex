# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Words do
  @moduledoc "How Checks and learning (#337) says a kind of check, a result, a finding and its place."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Words, as: Spend
  alias MishkaAutomationWeb.Evals.Words

  @doc "A kind of check."
  @spec kind(atom()) :: String.t()
  def kind(:rule), do: gettext("rule")
  def kind(:verifier), do: gettext("verifier")
  def kind(:judge), do: gettext("judge")

  @doc "The colours of a kind's pill."
  @spec kind_class(atom()) :: String.t()
  def kind_class(:rule), do: "bg-[#eef1fb] text-[#3d55b8]"
  def kind_class(:verifier), do: "bg-[#fbf0e3] text-[#8a5a00]"
  def kind_class(:judge), do: "bg-[#eeedfb] text-[#4f4bcc]"

  @doc "What a kind of check does."
  @spec kind_text(atom()) :: String.t()
  def kind_text(:rule),
    do:
      gettext(
        "A rule. Plain code reads the output, so the same work always gets the same answer."
      )

  def kind_text(:verifier),
    do: gettext("A verifier. It runs something real and reads the result.")

  def kind_text(:judge),
    do: gettext("A judge. A model reads the work, never the model that wrote it.")

  @doc "What asking a check costs."
  @spec cost(atom()) :: String.t()
  def cost(:model), do: gettext("a model")
  def cost(_free), do: gettext("free")

  @doc "What a failed check of `kind` does; a judge's word counts once it agreed with the site's people."
  @spec when_fails(atom(), String.t()) :: String.t()
  def when_fails(_kind, "note"), do: gettext("It is only written down")

  def when_fails(:judge, _counts),
    do: gettext("It only warns. Once the judge agreed with your people, a person is asked")

  def when_fails(_kind, "ask"), do: gettext("A person is asked")
  def when_fails(_kind, _hold), do: gettext("The step does not go on")

  @doc "What no answer of a check of `kind` does."
  @spec no_answer(atom()) :: String.t()
  def no_answer(:judge), do: gettext("Unknown, and the same as when it fails")
  def no_answer(_kind), do: gettext("Unknown, and the step waits")

  @doc "What a profile is for."
  @spec profile_text(atom()) :: String.t()
  def profile_text(:light),
    do: gettext("Light: the checks that are never wrong and cost nothing.")

  def profile_text(:standard), do: gettext("Standard: what most work needs.")
  def profile_text(:strict), do: gettext("Strict: everything, for work that goes public.")

  @doc "How many results passed, failed and gave no answer, in one line."
  @spec gates([atom()]) :: String.t()
  def gates([]), do: gettext("no result yet")

  def gates(gates) do
    count = Enum.frequencies(gates)

    [
      gettext("{$count} passed", count: count[:pass] || 0),
      count[:fail] && gettext("{$count} failed", count: count[:fail]),
      count[:unknown] && gettext("{$count} unknown", count: count[:unknown])
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  @doc "How many workflows use a pack."
  @spec used(non_neg_integer()) :: String.t()
  def used(0), do: gettext("nothing yet")

  def used(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  @doc "How many times."
  @spec times(non_neg_integer()) :: String.t()
  def times(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 time}}\n* {{{$count} times}}",
        count: count
      )

  @doc """
  What `numbers` (`t:MishkaAutomation.Evals.CheckHealth.numbers/0`) took each time it was asked, and what
  a model's answer cost, "7.4 s and $0.0040"; nil when it never answered.
  """
  @spec each(map()) :: String.t() | nil
  def each(%{asked: 0}), do: nil

  def each(%{asked: asked, ms: ms, cost: cost}) do
    time = Words.time(div(ms, asked))

    case cost do
      nil ->
        time

      cost ->
        gettext("{$time} and {$money}",
          time: time,
          money: cost |> Decimal.div(asked) |> Spend.cost(0, 4)
        )
    end
  end

  @doc "What was spent on `numbers` in all, or nil for none."
  @spec spent(map()) :: String.t() | nil
  def spent(%{cost: nil}), do: nil
  def spent(%{cost: cost}), do: Spend.cost(cost, 0)

  @doc "What became of a finding (`stands` loaded), and the tone of it in a list of a drawer."
  @spec seen(map()) :: %{text: String.t(), tone: atom()}
  def seen(%{state: :over, over_why: :fixed}), do: %{text: gettext("Fixed"), tone: :ok}

  def seen(%{state: :over, over_why: :let_through}),
    do: %{text: gettext("Let through"), tone: :mute}

  def seen(%{state: :over}), do: %{text: gettext("Its run was stopped"), tone: :mute}
  def seen(%{stands: false}), do: %{text: gettext("Its run is over"), tone: :mute}
  def seen(%{seen: :known}), do: %{text: gettext("Known"), tone: :mute}

  def seen(%{when_fails: :note}),
    do: %{text: gettext("New: only written down"), tone: :warn}

  def seen(_new), do: %{text: gettext("New: it blocks"), tone: :danger}

  @doc """
  How the repair of a finding (`repair` loaded) went, and its tone, or nil when its step was asked once
  and nothing came of it.
  """
  @spec repair(map()) :: %{text: String.t(), tone: atom()} | nil
  def repair(%{repair: %{passed_in: round}}) when is_integer(round),
    do: %{text: gettext("Repaired in round {$round}", round: round), tone: :ok}

  def repair(%{state: :over, over_why: :fixed}),
    do: %{text: gettext("Repaired in a later run"), tone: :ok}

  def repair(%{repair: %{rounds: [_one, _two | _more] = rounds}}),
    do: %{text: gettext("{$count} rounds, not fixed", count: length(rounds)), tone: :warn}

  def repair(_asked_once), do: nil

  @doc "What a finding's check answered, with the colours of its pill."
  @spec verdict(atom()) :: %{text: String.t(), class: String.t()}
  def verdict(:fail), do: %{text: gettext("Fail"), class: "bg-[#fbeef1] text-[#a23a52]"}
  def verdict(:no_result), do: %{text: gettext("Unknown"), class: "bg-[#fdf3dc] text-[#8a5a00]"}

  @doc "Where a finding is: its record or its workflow, then the place in it."
  @spec place(map()) :: String.t()
  def place(finding) do
    [finding.about || name(finding.workflow), finding.place || finding.step_name]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp name(%{name: name}), do: name
  defp name(_not_read), do: nil

  @doc "What stands where findings are, for a person who may not open workflows."
  @spec closed() :: String.t()
  def closed,
    do:
      gettext(
        "What checks find is part of a workflow's runs, and you may not open workflows here."
      )

  @doc "What the findings say when nothing was ever found of what they are kept to, `gone?` when it is not there."
  @spec nothing(boolean()) :: %{title: String.t(), text: String.t()}
  def nothing(true),
    do: %{
      title: gettext("There is no such thing here"),
      text: gettext("What the address names was taken away, or it never was on this site.")
    }

  def nothing(false),
    do: %{
      title: gettext("It has found nothing yet"),
      text: gettext("No finding is kept for what is picked above, in any view.")
    }

  @doc """
  What an empty list of findings says in the view `view` (`new`, `known`, `fixed`, `ended`, `all`), kept to
  `only` (its check, pack or workflow, in words) or to nothing.
  """
  @spec none(String.t(), String.t() | nil) :: %{title: String.t(), text: String.t()}
  def none(_view, {:words, words}),
    do: %{
      title: gettext("Nothing found for \"{$words}\"", words: words),
      text: gettext("It looks in what a check said, its name, the step and the place.")
    }

  def none("new", nil),
    do: %{
      title: gettext("Nothing new"),
      text:
        gettext(
          "No check found something it has not seen before. Known findings block nothing until they get worse."
        )
    }

  def none("known", nil),
    do: %{
      title: gettext("Nothing is marked as known"),
      text: gettext("A finding becomes known when a person marks it, with a reason.")
    }

  def none("fixed", nil),
    do: %{
      title: gettext("Nothing was repaired yet"),
      text:
        gettext(
          "When a check fails and the step repairs its work in the same run, it is listed here."
        )
    }

  def none("ended", nil),
    do: %{
      title: gettext("Nothing ended without a repair"),
      text: gettext("What a person let through, or whose run ended, is listed here.")
    }

  def none(_all, nil),
    do: %{
      title: gettext("Nothing was found yet"),
      text: gettext("The checks of your live runs found nothing so far.")
    }

  def none("all", only),
    do: %{
      title: gettext("No finding of {$only}", only: only),
      text: gettext("It found nothing on a live run so far.")
    }

  def none(view, only),
    do: %{
      title: none_of(view, only),
      text: gettext("There is none of this kind. Its other findings are under the other views.")
    }

  defp none_of("new", only), do: gettext("No new finding of {$only}", only: only)
  defp none_of("known", only), do: gettext("No known finding of {$only}", only: only)
  defp none_of("ended", only), do: gettext("No ended finding of {$only}", only: only)
  defp none_of("fixed", only), do: gettext("No fixed finding of {$only}", only: only)
end
