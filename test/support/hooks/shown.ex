# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.Shown do
  @moduledoc """
  An extension's step type that says on the level gate's card what it will do (`card/2`), with no
  mark of its own. It tells the test each time it runs.
  """
  use MishkaAutomation.StepType,
    key: "test.shown",
    label: "Shown",
    summary: "Says what it will do, and tells the test it did it.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    outcomes: ["ok"],
    settings: MishkaAutomation.Test.Hooks.Shown.Settings

  defmodule Settings do
    @moduledoc false
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :what, String.t(), derives: "validate(optional=[string])"
      field :fails, integer(), default: 0, derives: "validate(integer)"
    end
  end

  def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [__MODULE__]}}

  @impl MishkaAutomation.StepType
  def card(%{what: nil}, _context), do: nil
  def card(settings, _context), do: %{body: "It does: " <> settings.what}

  @impl Jido.Action
  def run(%{settings: settings}, context) do
    send(:persistent_term.get(__MODULE__), {:did, settings.what, context[:attempt]})

    case context[:attempt] <= settings.fails do
      true -> {:error, "Not yet."}
      false -> {:ok, %{outcome: "ok", output: %{}}}
    end
  end
end
