# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Names do
  @moduledoc """
  The names an event lacks (`MishkaAutomation.ChannelEvent`), for a platform that tells a room and a
  person by their ids alone: Slack does. What the same account told with a name in the last seven days
  is taken, else the platform is asked (`c:MishkaAutomation.Channels.Platform.named/2`), so somebody who
  was renamed has the new name within a week.

  A name the platform does not say is left out, and asked for again with the next event. A platform
  that names both itself costs nothing here; for any other it is one query for each missing name.
  """

  require Ash.Query

  alias MishkaAutomation.{ChannelAccount, ChannelEvent}
  alias MishkaAutomation.Channels.Accounts

  @engine %{private: %{ash_oban?: true}}

  @doc "`event` with the names of its room and its person, as far as they are known."
  @spec fill(ChannelEvent.t(), ChannelAccount.t()) :: ChannelEvent.t()
  def fill(event, account) do
    with {:ok, platform} <- Accounts.platform(account),
         true <- function_exported?(platform, :named, 2) do
      event |> person(account, platform) |> room(account, platform)
    else
      _it_names_both -> event
    end
  end

  defp person(%{from_external_id: id, from_name: nil} = event, account, platform)
       when is_binary(id),
       do: %{
         event
         | from_name:
             told(event, :from_external_id, :from_name) || ask(platform, {:person, id}, account)
       }

  defp person(event, _account, _platform), do: event

  # A direct chat has the name of who is in it.
  defp room(%{room_name: nil, room_kind: :direct} = event, _account, _platform),
    do: %{event | room_name: event.from_name}

  defp room(%{room_external_id: id, room_name: nil} = event, account, platform)
       when is_binary(id),
       do: %{
         event
         | room_name:
             told(event, :room_external_id, :room_name) || ask(platform, {:room, id}, account)
       }

  defp room(event, _account, _platform), do: event

  defp told(event, id, name) do
    ChannelEvent
    |> Ash.Query.for_read(:engine_read, %{}, tenant: event.site_id, context: @engine)
    |> Ash.Query.filter(
      account_id == ^event.account_id and inserted_at > ago(7, :day) and
        ^Ash.Expr.ref(id) == ^Map.fetch!(event, id) and not is_nil(^Ash.Expr.ref(name))
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.select([name])
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> then(&(&1 && Map.fetch!(&1, name)))
  end

  defp ask(platform, what, account) do
    case platform.named(what, Accounts.value(account, platform, nil)) do
      {:ok, name} -> String.slice(name, 0, 200)
      :unknown -> nil
    end
  end
end
