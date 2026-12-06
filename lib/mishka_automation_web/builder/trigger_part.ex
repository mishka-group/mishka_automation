# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.TriggerPart do
  @moduledoc """
  How a workflow starts, as its own part on the builder's canvas (#33): the first card of the first
  group, drawn in the Triggers colour ("A URL arrives" in the design). It is the draft's main
  trigger, the first of its `triggers` (`MishkaAutomation.Workflow.Trigger`), never a step: the
  engine never runs it, it has no status of its own, and it cannot be moved, removed or renamed by
  hand.

  On the builder's graph it is a node with the id `"trigger"` and the type `"trigger"`, whose
  `data` holds that trigger as the draft keeps it, under `"trigger"`
  (`%{"trigger" => %{"type", "settings"}}`); `MishkaAutomationWeb.Builder.Document` puts it there
  on load and takes it out on save. The
  library's Triggers family (`entries/0`) sets it: pressing "Schedule" makes the trigger a schedule
  as one undo step (`MishkaCmsCore.Builder.Kind.Document`'s `{:ops, ops, label}`), and the Step tab
  sets up what it starts on ("Starts as").
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Trigger
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons

  @id "trigger"
  @order ~w(schedule webhook event chat signal manual)

  @doc "The id and the type of the trigger's node on the builder's graph."
  @spec id() :: String.t()
  def id, do: @id

  @doc "Whether a node of the builder's graph is the trigger."
  @spec trigger?(map() | nil) :: boolean()
  def trigger?(%{type: @id}), do: true
  def trigger?(%{"type" => @id}), do: true
  def trigger?(_node), do: false

  @doc "The main trigger a draft keeps, the first of its `triggers`, or a trigger by hand when it keeps none."
  @spec of_draft(map()) :: map()
  def of_draft(%{"triggers" => [%{"type" => type} = trigger | _]}) when is_binary(type),
    do: trigger

  def of_draft(_draft), do: %{"type" => "manual"}

  @doc """
  The trigger's node: in `group`, first, with the trigger in its data, and the workflow's own time
  limit for a run (`limits.max_run_seconds`, `nil` for the site's), which is set up beside it.
  """
  @spec node(map(), String.t(), integer() | nil) :: map()
  def node(trigger, group, run_limit \\ nil) do
    %{
      id: @id,
      container: group,
      type: @id,
      label: label(trigger["type"]),
      line: line(trigger),
      icon: icon(trigger["type"]),
      tone: "trigger",
      data: %{"trigger" => trigger, "max_run_seconds" => run_limit}
    }
  end

  @doc "The workflow's own time limit for a run its node holds, or `nil` for the site's."
  @spec run_limit(map()) :: non_neg_integer() | nil
  def run_limit(%_{} = node), do: node |> Map.from_struct() |> run_limit()

  def run_limit(node) do
    case stringified(node)["data"] do
      %{"max_run_seconds" => seconds} when is_integer(seconds) and seconds >= 0 -> seconds
      _none -> nil
    end
  end

  @doc "The trigger its node holds."
  @spec of_node(map()) :: map()
  def of_node(%_{} = node), do: node |> Map.from_struct() |> of_node()

  def of_node(node) do
    data = stringified(node)["data"] || %{}
    of_draft(%{"triggers" => [data["trigger"]]})
  end

  # The graph keeps what an op put in a node's data with the keys it was given, atoms or text; the
  # draft keeps text.
  defp stringified(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stringified(value)} end)

  defp stringified(value), do: value

  @doc """
  The Triggers family of the library: one tile per way a workflow starts, pressed to set it
  (`pick: false`). Carried a little, a tile says so on the canvas (`drag_tip`).
  """
  @spec entries() :: [map()]
  def entries do
    for type <- @order do
      %{
        key: "trigger." <> type,
        trigger: type,
        label: label(type),
        icon: icon(type),
        svg: Icons.path(icon(type)),
        line: Design.trigger_text(%{"type" => type}),
        pick: false,
        drag_tip:
          gettext("A trigger is not dragged. Press it to change how the first group starts.")
      }
    end
  end

  @doc """
  The ops that make `type` the workflow's trigger, and the name of that undo step. Settings of
  the same type are kept; another type starts with none.
  """
  @spec set(String.t(), map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def set(type, document) do
    case type in Trigger.types() and Enum.find(nodes(document), &trigger?/1) do
      false ->
        {:error, gettext("This way to start is not known.")}

      nil ->
        {:error, gettext("This workflow has no group to start in. Add a group first.")}

      node ->
        current = of_node(node)

        trigger =
          case current["type"] do
            ^type -> current
            _other -> %{"type" => type}
          end

        {:ops,
         [
           %{"kind" => "set_data", "id" => @id, "path" => ["trigger"], "value" => trigger},
           %{"kind" => "rename", "id" => @id, "label" => label(type)}
         ], gettext("The workflow starts: %{how}", how: label(type))}
    end
  end

  defp nodes(%{nodes: nodes}) when is_list(nodes), do: nodes
  defp nodes(%{"nodes" => nodes}) when is_list(nodes), do: nodes
  defp nodes(_document), do: []

  @doc "The name of a way to start, as the library's tile and the card say it."
  @spec label(String.t() | nil) :: String.t()
  def label("schedule"), do: gettext("Schedule")
  def label("webhook"), do: gettext("Webhook")
  def label("event"), do: gettext("CMS event")
  def label("chat"), do: gettext("Chat message")
  def label("signal"), do: gettext("Signal")
  def label(_manual), do: gettext("By hand")

  @doc "The design icon of a way to start."
  @spec icon(String.t() | nil) :: String.t()
  def icon(type) do
    case Enum.find(Design.trigger_kinds(), &(Atom.to_string(&1) == type)) do
      nil -> "play"
      kind -> Design.trigger_kind(kind).icon
    end
  end

  @doc ~s(The small line under the trigger's name: what it starts on, "On a schedule · 0 9 * * 1".)
  @spec line(map()) :: String.t()
  def line(trigger), do: Design.trigger_text(trigger)

  @doc "The guarded module of the trigger's settings, or `nil` when it takes none."
  @spec settings_module(map()) :: module() | nil
  def settings_module(%{"type" => type}) when is_binary(type) do
    case type in Trigger.types() do
      true -> Trigger.settings_module(type)
      false -> nil
    end
  end

  def settings_module(_trigger), do: nil

  @doc "Whether `trigger` is set up: it takes no settings, or its settings build with its module."
  @spec set_up?(map()) :: boolean()
  def set_up?(trigger) do
    case settings_module(trigger) do
      nil -> true
      module -> match?({:ok, _built}, module.builder(trigger["settings"] || %{}))
    end
  end
end
