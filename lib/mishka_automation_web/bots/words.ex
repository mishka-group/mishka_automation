# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Words do
  @moduledoc "How the pages say the state of a bot and of an item of its mailbox (#38, #59)."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Design

  @doc "The pill of a bot's state."
  @spec state(atom()) :: map()
  def state(:awake),
    do: :ok |> Design.tone() |> Map.merge(%{label: gettext("Awake"), pulse: "mk-pulse-g"})

  def state(:asleep), do: entry(:mute, gettext("Asleep"))
  def state(:paused), do: entry(:warn, gettext("Paused"))
  def state(:archived), do: entry(:mute, gettext("Archived"))

  @doc "The pill of an item: it waits, the bot is on it, it answered, or it could not."
  @spec item(map()) :: map()
  def item(%{state: :waiting, not_before: %DateTime{}}),
    do: entry(:warn, gettext("Waits for tomorrow"))

  def item(%{state: :waiting}), do: entry(:mute, gettext("Waits"))

  def item(%{state: :taken, asks: true}), do: entry(:warn, gettext("Waits for a person"))

  def item(%{state: :taken}),
    do:
      :info
      |> Design.tone()
      |> Map.merge(%{label: gettext("It works on it"), pulse: "mk-pulse-i"})

  def item(%{state: :answered}), do: entry(:ok, gettext("Answered"))
  def item(%{state: :failed}), do: entry(:bad, gettext("No answer"))

  defp entry(tone, label), do: tone |> Design.tone() |> Map.put(:label, label)

  @doc "What an item is."
  @spec kind(map()) :: String.t()
  def kind(%{kind: :question}), do: gettext("Question")
  def kind(_item), do: gettext("Work")

  @doc "What a bot holds, for a row."
  @spec holds(non_neg_integer()) :: String.t()
  def holds(0), do: gettext("nothing")

  def holds(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 item}}\n* {{{$count} items}}",
        count: count
      )

  @doc "What a wake or a month cost."
  @spec cost(Decimal.t() | nil) :: String.t()
  def cost(nil), do: "-"
  def cost(cost), do: Words.cost(cost, 0)

  @doc "Who wrote an item (`from_name`), as `reader` reads it."
  @spec writer(map(), map()) :: String.t()
  def writer(%{from_id: id}, %{id: id}), do: gettext("You")
  def writer(%{from_name: name}, _reader) when is_binary(name), do: name
  def writer(_item, _reader), do: gettext("A person")

  @doc "Who answers for a bot (`owner_name`)."
  @spec owner(map()) :: String.t()
  def owner(%{owner_name: name}) when is_binary(name), do: name
  def owner(_bot), do: gettext("Nobody")
end
