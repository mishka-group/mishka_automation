# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.Source do
  @moduledoc """
  The questions extensions ship for Knowledge's suite (`knowledge.shipped`, a
  `MishkaAutomation.Evals.Source`), on `"knowledge:eval:cases"`: an extension with a linked source
  adds the questions its own pages must answer with a list of maps, and names no eval module.

  The event is handed `%{site_id:, suite: %{id:, part:, name:}, cases: []}`; a plugin adds its
  cases, each a map of `name`, `question`, `expect` (a list of maps, each of `note_id`,
  `record_id`, `item_id`, `title`, `address` or `slug`), and optionally `source` (a linked source's
  key, whose memories it asks), `memory_id`, `within` and `held`
  (`MishkaAutomation.Knowledge.Eval.Case`). A plugin's case is kept by its name: a person may hold
  it back, never change or remove it; one a plugin no longer ships is removed
  (`MishkaAutomation.Evals.Shipped`). While a plugin of the event cannot run, the cases kept stay.

  A case that does not build is dropped and told on
  `[:mishka_cms, :automation_knowledge, :plugin, :dropped]` (`what: :eval_case`).
  """

  use MishkaAutomation.Evals.Source,
    key: "knowledge.shipped",
    label: "Questions extensions ship",
    summary: "The questions an extension's own pages must answer.",
    subjects: ["knowledge.search"]

  alias MishkaAutomation.Knowledge.{Eval, Parser}
  alias MishkaInstaller.Event.Hook

  @impl true
  def offer(suite) do
    data = %{site_id: suite.site_id, suite: Map.take(suite, [:id, :part, :name]), cases: []}

    case Hook.call(Eval.cases_event(), data) do
      %{cases: cases} when is_list(cases) -> {:ok, Enum.flat_map(cases, &example/1)}
      _cannot -> :keep
    end
  end

  defp example(shape) when is_map(shape) do
    case Eval.Case.builder(shape) do
      {:ok, kase} -> [example_of(kase)]
      {:error, _errors} -> dropped()
    end
  end

  defp example(_shape), do: dropped()

  defp example_of(kase) do
    %{
      name: kase.name,
      input: %{
        "question" => kase.question,
        "memory_id" => kase.memory_id,
        "source" => kase.source
      },
      expect: [Eval.FoundWithin.expect(kase.expect, kase.within)],
      held: kase.held
    }
  end

  defp dropped do
    Parser.dropped(__MODULE__, :eval_case)
    []
  end
end
