# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.ForEach do
  @moduledoc """
  Runs the steps after it once for each item of a list the run holds (`items`, a path such as
  `steps.fetch.output.items`), or a fixed number of times with no list (`times`, the items then
  1 to the count), and a `MishkaAutomation.StepType.Join` gathers them. A group
  whose steps run for each item compiles to one (`MishkaAutomation.Workflow.Draft.compile/1`).

  The engine opens a gate and one branch per item (`MishkaAutomation.Engine.Branches`); a step in
  a branch reads its item as `item` and its place as `index`.
  """

  use MishkaAutomation.StepType,
    key: "for_each",
    label: "For each",
    summary: "Runs the steps after it once for each item of a list.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.ForEach.Settings

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "loop, repeat, iterate, every item, each row, batch"

  defmodule Settings do
    @moduledoc "The list a for-each step goes through, by its path in the run, or how many times it runs."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :items, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$])"

      field :times, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=1000000])",
        doc:
          "How many times it runs when it goes through no list; each run's item is 1 to the count."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{items: gettext("The list it goes through"), times: gettext("How many times")}

  @impl MishkaAutomation.StepType
  @doc "The list it goes through."
  def reads(%{"items" => path}) when is_binary(path), do: [path]
  def reads(_a_count), do: []

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
