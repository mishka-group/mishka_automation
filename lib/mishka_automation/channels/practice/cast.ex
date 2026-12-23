# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Cast do
  @moduledoc """
  Who and what the practice chat has on its page (`MishkaAutomation.Channels.Practice`): two people,
  the private chat of each, and one group both are in.
  """

  alias MishkaAutomation.Channels.Practice.World

  @people [%{id: "41", name: "Lena Fischer"}, %{id: "42", name: "Omar Haddad"}]
  @group %{id: "g7", name: "Support chat", kind: :group}
  @rooms Enum.map(@people, &%{id: "p" <> &1.id, name: &1.name, kind: :direct}) ++ [@group]

  @doc "The two people."
  @spec people() :: [World.person()]
  def people, do: @people

  @doc "Their private chats and the group."
  @spec rooms() :: [World.room()]
  def rooms, do: @rooms

  @doc "The room `room` with who writes in it: the one whose chat it is, or `person` in the group."
  @spec scene(term(), term()) :: {:ok, World.room(), World.person()} | :error
  def scene(room, person) do
    with %{} = room <- Enum.find(@rooms, &(&1.id == room)),
         %{} = person <- Enum.find(@people, &(&1.id == whose(room, person))) do
      {:ok, room, person}
    else
      nil -> :error
    end
  end

  defp whose(%{kind: :direct, id: "p" <> id}, _person), do: id
  defp whose(_group, person), do: person

  @doc "The bot of the site `site_id` with the number `id`, `{token, bot}`, or nil."
  @spec bot(String.t(), term()) :: {String.t(), map()} | nil
  def bot(site_id, id),
    do: site_id |> World.bots() |> Enum.find(fn {_token, bot} -> bot.id == id end)
end
