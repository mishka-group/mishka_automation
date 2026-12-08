# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.Gate do
  @moduledoc """
  What a step does to the world, read the same way by the engine, the Decisions card and the
  Trust page (#37, #121).

  ## Facts

  `facts/2` reads a step with its step type's values (`MishkaAutomation.StepType`): its `effect`,
  whether it `publishes`, and its `risk_class` (`MishkaAutomation.RiskClass`). A step may be
  stricter than its type and never looser (`MishkaAutomation.Workflow.Step`): its own `effect`
  counts only when it is stronger, its own `publishes` only adds, and the type's risk class wins
  over the step's.

  ## Kinds of step

  `kind/1` puts the facts in one of the kinds the Trust page names:

  | Kind | When |
  |---|---|
  | `"read"` | effect `:none` on a step that acts (a tool, a check, an AI step, an agent) |
  | `"undo"` | effect `:undoable`: a change the CMS keeps the old state of |
  | `"outside"` | effect `:outside`: it reaches another system |
  | `"permanent"` | effect `:permanent`, or it publishes |

  A step that only steers the run (a condition, a delay, a split, a join, a person's card) has no
  kind (`nil`).
  """

  alias MishkaAutomation.Plugins

  @order %{none: 0, undoable: 1, outside: 2, permanent: 3}
  @effects %{"undoable" => :undoable, "outside" => :outside, "permanent" => :permanent}
  @steering [:branch, :human, :auto]

  @typedoc "What a step does, as `facts/2` reads it."
  @type facts :: %{
          type: String.t() | nil,
          kind: atom() | nil,
          effect: atom(),
          publishes: boolean(),
          risk_class: String.t() | nil
        }

  @doc "The kinds of step, in the order the Trust page draws them."
  @spec kinds() :: [String.t()]
  def kinds, do: ~w(read undo outside permanent)

  @doc """
  The facts of `step` (a `MishkaAutomation.Workflow.Step`, or its stored map) with its step type's
  values `info` (`MishkaAutomation.Plugins.values/1` or `info/0`), or nil when the type is not
  installed: then the step's own fields are all there is.
  """
  @spec facts(map() | nil, map() | nil) :: facts()
  def facts(step, nil), do: facts(step, %{key: field(step, :type), kind: nil, effect: :none})

  def facts(step, info) do
    %{
      type: info.key,
      kind: info.kind,
      effect: stronger(info.effect, own_effect(field(step, :effect))),
      publishes: Map.get(info, :publishes) == true or field(step, :publishes) == true,
      risk_class: Map.get(info, :risk_class) || blank(field(step, :risk_class))
    }
  end

  @doc "The facts of `step`, its step type found by its `type` among the installed ones."
  @spec of(map()) :: facts()
  def of(step) do
    case Plugins.fetch(:step_types, field(step, :type)) do
      {:ok, module} -> facts(step, Plugins.values(module))
      :error -> facts(step, nil)
    end
  end

  @doc "The kind of step of `facts`, or nil for a step that only steers the run."
  @spec kind(facts()) :: String.t() | nil
  def kind(%{publishes: true}), do: "permanent"
  def kind(%{effect: :permanent}), do: "permanent"
  def kind(%{effect: :outside}), do: "outside"
  def kind(%{effect: :undoable}), do: "undo"
  def kind(%{kind: kind}) when kind in @steering, do: nil
  def kind(%{kind: nil, effect: :none}), do: nil
  def kind(%{effect: :none}), do: "read"

  defp stronger(type_effect, nil), do: type_effect

  defp stronger(type_effect, own) do
    case @order[own] > @order[type_effect] do
      true -> own
      false -> type_effect
    end
  end

  defp own_effect(effect) when is_atom(effect) and is_map_key(@order, effect), do: effect
  defp own_effect(effect) when is_binary(effect), do: Map.get(@effects, effect)
  defp own_effect(_effect), do: nil

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value), do: value

  defp field(nil, _name), do: nil
  defp field(%{} = step, name) when is_map_key(step, name), do: Map.get(step, name)
  defp field(%{} = step, name), do: Map.get(step, Atom.to_string(name))
end
