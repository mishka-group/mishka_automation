# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.ForEach do
  @moduledoc """
  Runs the steps after it once for each item of a list the run holds (`items`, a path such as
  `steps.fetch.output.items`), and a `MishkaAutomation.StepTypes.Join` gathers them. A group
  whose steps run for each item compiles to one (`MishkaAutomation.Workflow.Draft.compile/1`).

  The engine opens a gate and one branch per item (`MishkaAutomation.Engine.Branches`); a step in
  a branch reads its item as `item` and its place as `index`.
  """

  use MishkaAutomation.StepType,
    key: "for_each",
    kind: :branch,
    effect: :none,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepTypes.ForEach.Settings

  defmodule Settings do
    @moduledoc "The list a for-each step goes through, by its path in the run."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :items, String.t(),
        enforce: true,
        derives:
          "sanitize(trim) validate(string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"
    end
  end

  @impl MishkaAutomation.StepType
  def label, do: gettext("For each")

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{items: gettext("The list it goes through")}

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Runs the steps after it once for each item of a list.")

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
