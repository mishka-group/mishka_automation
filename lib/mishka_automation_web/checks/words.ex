# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Words do
  @moduledoc "How Checks and learning (#337) says a kind of check, a gate, a finding and its place."

  use Gettext, backend: MishkaCmsCore.Gettext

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

  @doc "How many gates passed, failed and gave no answer, in one line."
  @spec gates([atom()]) :: String.t()
  def gates([]), do: gettext("no gate yet")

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

  @doc "Whether a finding is new or known."
  @spec seen(atom()) :: String.t()
  def seen(:new), do: gettext("New")
  def seen(:known), do: gettext("Known")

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

  @doc "The title of a list with no finding, in the view `seen` (nil for all)."
  @spec none_title(String.t() | nil) :: String.t()
  def none_title("known"), do: gettext("Nothing is marked as known")
  def none_title(_new_or_all), do: gettext("Nothing new")

  @doc "Why it is empty."
  @spec none_text(String.t() | nil) :: String.t()
  def none_text("known"),
    do: gettext("A finding becomes known when a person marks it, with a reason.")

  def none_text("new"),
    do:
      gettext(
        "No check found something it has not seen before. Known findings block nothing until they get worse."
      )

  def none_text(_all),
    do: gettext("The checks of your live runs found nothing that still stands.")
end
