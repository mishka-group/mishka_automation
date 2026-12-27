# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.AsksWhen do
  @moduledoc """
  A tool's own rule in words, wherever a page says what the tool may do: a Blog post's update "Runs
  alone" and also "Asks first for one that is published or scheduled". Its `rule_when` is about what
  a call sets, its `rule_on` about the record the call changes (`MishkaAutomation.Hub.Rules`, "A
  rule about some input"), and one sentence says both. No query.

      AsksWhen.text(Tools.of("blog:blog_post:update"))
      #=> "Asks first for one that is published or scheduled"
      AsksWhen.text(Tools.of("blog:comment:update"))
      #=> "Asks first for one that is approved, and to make one approved, flagged or spam"
      AsksWhen.text(Tools.of("runtime:page:update"))
      #=> "Asks first for one that is active"
      AsksWhen.text(Tools.of("runs.run:start"))
      #=> "Asks first when sandbox is false"
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaCmsCore.Localized

  # The inputs whose value alone says what the record is: "one that is published".
  @states ["status", "state", :status, :state]
  # The switches whose name says it when they are on: "one that is active".
  @switches ["active", :active]

  @doc "What `tool` does with the values its own rule names, one sentence with no full stop, or nil for a tool whose rule names none."
  @spec text(map()) :: String.t() | nil
  def text(%{rule: rule} = tool) when rule in [:ask, :person, :never] do
    case {some(Map.get(tool, :rule_when)), some(Map.get(tool, :rule_on))} do
      {nil, nil} -> nil
      {set, there} when is_nil(there) or is_nil(set) or set == there -> one(rule, set || there)
      {set, there} -> both(rule, set, there)
    end
  end

  def text(_tool), do: nil

  defp some(%{} = values) when map_size(values) > 0, do: values
  defp some(_none), do: nil

  defp one(rule, values) do
    case {rule, state(values)} do
      {:ask, nil} -> gettext("Asks first when {$what}", what: inputs(values))
      {:ask, values} -> gettext("Asks first for one that is {$values}", values: values)
      {:person, _state} -> gettext("Only a person when {$what}", what: inputs(values))
      {:never, _state} -> gettext("Never when {$what}", what: inputs(values))
    end
  end

  defp both(rule, set, there) do
    case {rule, state(there), state(set)} do
      {:ask, now, made} when is_binary(now) and is_binary(made) ->
        gettext("Asks first for one that is {$now}, and to make one {$made}",
          now: now,
          made: made
        )

      {:ask, _now, _made} ->
        gettext("Asks first when {$now}, and when a call says {$made}",
          now: inputs(there),
          made: inputs(set)
        )

      {:person, _now, _made} ->
        gettext("Only a person when {$now}, and when a call says {$made}",
          now: inputs(there),
          made: inputs(set)
        )

      {:never, _now, _made} ->
        gettext("Never when {$now}, and when a call says {$made}",
          now: inputs(there),
          made: inputs(set)
        )
    end
  end

  @doc "The reason a card gives when the rule of the tool's extension asked for this call: `wanted`, the values that brought it in."
  @spec why(map()) :: String.t()
  def why(wanted) do
    case state(wanted) do
      nil ->
        plain("default", gettext_noop("The extension of this tool asks first when {$what}."),
          what: inputs(wanted)
        )

      values ->
        plain(
          "default",
          gettext_noop("The extension of this tool asks first for one that is {$values}."),
          values: values
        )
    end
  end

  defp state(wanted) do
    case Enum.to_list(wanted) do
      [{name, values}] when name in @states -> values(values)
      [{name, [on]}] when name in @switches and on in [true, "true"] -> values(name)
      _others -> nil
    end
  end

  defp inputs(wanted) do
    wanted
    |> Enum.map(fn {name, values} ->
      plain("default", gettext_noop("{$input} is {$values}"),
        input: name |> to_string() |> String.replace("_", " "),
        values: values(values)
      )
    end)
    |> Localized.list(list_style: :or)
  end

  defp values(values),
    do:
      values
      |> List.wrap()
      |> Enum.map(&(&1 |> to_string() |> String.replace("_", " ")))
      |> Localized.list(list_style: :or)
end
