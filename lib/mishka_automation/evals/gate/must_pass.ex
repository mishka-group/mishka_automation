# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate.MustPass do
  @moduledoc """
  Stops a publish when an example that must pass fails on every try (`publish.must_pass`, #332), at any
  size of the suite. A rule must pass unless a person said the example may pass without it. Only an
  example the draft was asked counts: one that kept its answer fails on the live version too.
  """

  use MishkaAutomation.Evals.Gate,
    key: "publish.must_pass",
    label: "An example that must pass",
    summary: "A publish stops when an example that must pass fails on every try.",
    subjects: ["workflow.steps"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why
  import MishkaCmsCore.Localized, only: [plain: 3]

  @impl true
  def decide(%{why: why, report: %{"publish" => %{"must_count" => 0}}}) when is_tried(why),
    do: {:open, ""}

  def decide(%{why: why, report: %{"publish" => %{"must" => must} = kept}})
      when is_tried(why) do
    said = Enum.map(must, &one/1) ++ more(kept["must_count"] - length(must)) ++ [rule(must)]
    {:stop, Enum.join(said, " ")}
  end

  def decide(_run), do: :not_mine

  defp one(%{"name" => name, "said" => said}),
    do: plain("default", gettext_noop("\"{$name}\": {$said}"), name: name, said: said)

  defp more(count) when count > 0,
    do: [plain("default", gettext_noop("And {$count} more."), count: count)]

  defp more(_none), do: []

  defp rule([%{"case_id" => id}]) when is_binary(id),
    do: plain("default", gettext_noop("This example must pass."), [])

  defp rule(_more), do: plain("default", gettext_noop("These examples must pass."), [])
end
