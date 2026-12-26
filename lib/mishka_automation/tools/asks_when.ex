# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.AsksWhen do
  @moduledoc """
  A tool's own rule about some input in words, wherever a page says what the tool may do: a Blog
  post's update "Runs alone" and also "Asks first for one that is published or scheduled", since its
  `rule_when` holds for what a call sets and for the record it changes
  (`MishkaAutomation.Hub.Rules`, "A rule about some input"). No query.

      AsksWhen.text(Tools.of("blog:blog_post:update"))
      #=> "Asks first for one that is published or scheduled"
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
  def text(%{rule: rule, rule_when: %{} = wanted}) when map_size(wanted) > 0 do
    case {rule, state(wanted)} do
      {:ask, nil} -> gettext("Asks first when {$what}", what: inputs(wanted))
      {:ask, values} -> gettext("Asks first for one that is {$values}", values: values)
      {:person, _state} -> gettext("Only a person when {$what}", what: inputs(wanted))
      {:never, _state} -> gettext("Never when {$what}", what: inputs(wanted))
      _no_rule -> nil
    end
  end

  def text(_tool), do: nil

  @doc "The reason a card gives when the rule `when` of the tool's extension asked for this call."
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
