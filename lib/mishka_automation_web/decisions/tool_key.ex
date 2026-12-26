# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.ToolKey do
  @moduledoc """
  The key of the tool a card asks about, small under the card's title: the title says the name the
  Library gives it, and the key is what an agent, a log and the tool's address say. An agent's card
  from the hub keeps it as `tool`, a workflow's step as its one entry of `calls`; a card about several
  tools, or none, shows no key.
  """
  use Phoenix.Component

  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Components

  attr(:decision, :map, required: true, doc: "the card's `decision`")

  def line(assigns) do
    assigns = assign(assigns, :key, key(assigns.decision))

    ~H"""
    <span
      :if={@key}
      class={[
        "mt-0.5 block text-[10.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]",
        Components.mono_font()
      ]}
      data-testid="card-tool-key"
    >
      {@key}
    </span>
    """
  end

  @doc """
  `card` with its tool by the name the Library gives it now, where its title was kept with the key: a
  card that waits since before titles said names. No query.
  """
  @spec titled(map()) :: map()
  def titled(%{title: "" <> title, decision: %{} = decision} = card) do
    case key(decision) do
      nil -> card
      key -> %{card | title: String.replace(title, key, Tools.name_of(key))}
    end
  end

  def titled(card), do: card

  defp key(%{"tool" => "" <> key}), do: key
  defp key(%{"calls" => [%{"name" => "" <> key}]}), do: key
  defp key(_decision), do: nil
end
