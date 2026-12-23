# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.TouchPage do
  @moduledoc """
  A step type for the loop guard's tests (#147) that writes a CMS record the way a real one does:
  it changes the title of the core page the run's event handed (`input.id`), from `a` to `b`, `b`
  to `c` and `c` to `a`, passing its context's origin on (`MishkaAutomation.Engine.Origin.opts/2`),
  so the save fires `cms_core:page:after_save` with `meta.origin`. It counts its calls
  (`calls/0`), each one page save.
  """
  use MishkaAutomation.StepType,
    key: "test.touch_page",
    label: "Touch the page",
    summary: "Turns the page's title to the next letter.",
    kind: :tool,
    effect: :undoable,
    repeat: :unsafe,
    outcomes: ["ok"],
    writes: ["cms_core:page"]

  alias MishkaAutomation.Engine.Origin

  @next %{"a" => "b", "b" => "c", "c" => "a"}
  @table :automation_test_touch_page

  @impl Jido.Action
  def run(%{input: input}, context) do
    :ets.update_counter(@table, :calls, 1, {:calls, 0})

    page =
      Ash.get!(MishkaCmsCore.Runtime.Page, get_in(input, ["input", "id"]),
        tenant: context.site_id,
        authorize?: false
      )

    title = Map.get(@next, page.title, "a")

    page
    |> Ash.Changeset.for_update(:master_update, %{title: title}, authorize?: false)
    |> Ash.update!(Origin.opts(context))

    {:ok, %{outcome: "ok", output: %{"title" => title}}}
  end

  @doc "Makes its count of calls 0, in a table the calling process owns."
  @spec reset() :: :ok
  def reset do
    if :ets.whereis(@table) != :undefined, do: :ets.delete(@table)
    :ets.new(@table, [:named_table, :public, :set])
    :ok
  end

  @doc "How many times a step of it ran since `reset/0`."
  @spec calls() :: non_neg_integer()
  def calls do
    case :ets.lookup(@table, :calls) do
      [{:calls, calls}] -> calls
      [] -> 0
    end
  end
end

defmodule MishkaAutomation.Test.TouchPageInMemory do
  @moduledoc "`MishkaAutomation.Test.TouchPage` as a step type that may run in memory (#147)."
  use MishkaAutomation.StepType,
    key: "test.touch_page_in_memory",
    label: "Touch the page, in memory",
    summary: "Turns the page's title to the next letter.",
    kind: :tool,
    effect: :undoable,
    repeat: :unsafe,
    memory: true,
    outcomes: ["ok"],
    writes: ["cms_core:page"]

  @impl Jido.Action
  defdelegate run(params, context), to: MishkaAutomation.Test.TouchPage
end
