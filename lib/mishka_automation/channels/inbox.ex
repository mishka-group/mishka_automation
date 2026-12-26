# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Inbox do
  @moduledoc """
  What becomes of an event a chat told, once its row is kept (`MishkaAutomation.ChannelEvent`,
  #48): it gets the names its platform did not say (`MishkaAutomation.Channels.Names`), its room
  appears (`MishkaAutomation.ChannelRoom`), and it is told to whoever waits for a chat
  (`MishkaAutomation.Channels.heard/1`). The job of the row runs it, so a node that dies in the
  middle does it again; who takes an event does its work once for one event.

  An account that is still being connected, or has ended, has its events kept and told to nobody.
  One that is paused has them wait (`MishkaAutomation.ChannelAccount`), and so has a room that is
  held (`MishkaAutomation.ChannelRoom`).

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :told]` for each event, with the measurement `:ms` from
      its row to here and the metadata `:site_id`, `:account_id`, `:platform`, `:kind`, `:state` and
      `:taken_by`.
  """

  alias MishkaAutomation.{ChannelAccount, ChannelEvent, ChannelRoom, Channels}
  alias MishkaAutomation.Channels.{Heard, Names, People, Secrets}

  @told [:mishka_cms, :automation_channel, :told]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of an event told, see the moduledoc."
  @spec told_event() :: [atom()]
  def told_event, do: @told

  @doc "Tells `event`, whose room and account are found by its row. Answers the row as it is now."
  @spec tell(ChannelEvent.t()) :: ChannelEvent.t()
  def tell(event) do
    account = account(event)

    case account.state do
      :paused -> event
      state -> event |> Names.fill(account) |> told_in_room(account, state)
    end
  end

  defp told_in_room(event, account, state), do: event |> room() |> told(event, account, state)

  defp account(event),
    do:
      Ash.get!(ChannelAccount, event.account_id,
        action: :engine_read,
        tenant: event.site_id,
        context: @engine
      )

  # An event with no name of its room leaves the name the room has.
  defp known(%{room_name: nil}), do: [:kind, :seen_at, :out_at]
  defp known(_event), do: [:name, :kind, :seen_at, :out_at]

  defp room(event) do
    room =
      ChannelRoom
      |> Ash.Changeset.for_create(
        :see,
        %{
          account_id: event.account_id,
          external_id: event.room_external_id,
          name: event.room_name,
          kind: event.room_kind
        },
        call(event)
      )
      |> Ash.create!(upsert_fields: known(event))

    if event.kind == :removed,
      do: room |> Ash.Changeset.for_update(:left, %{}, call(event)) |> Ash.update!(),
      else: room
  end

  defp told(room, event, account, state) when state in [:connecting, :disconnected] do
    first_heard(account)
    ended(event, account, room, %{state: :kept})
  end

  defp told(room, event, account, _on) do
    outcome = event |> heard(account, room) |> Channels.heard()

    attrs = %{
      state: :told,
      taken_by: outcome && outcome.by,
      note: outcome && String.slice(outcome.note, 0, 500)
    }

    ended(event, account, room, Map.merge(attrs, unkept(outcome || %{}, event)))
  end

  # What is not kept of a message: the code in it, or anything of who wrote it.
  defp unkept(%{forget: true}, event),
    do: %{
      text: nil,
      from_name: nil,
      from_external_id: nil,
      room_name: if(event.room_kind == :direct, do: nil, else: event.room_name)
    }

  defp unkept(%{hide: true}, _event), do: %{text: nil}
  defp unkept(_outcome, _event), do: %{}

  # The step of connecting that waits for the first message ends with it.
  defp first_heard(%{state: :connecting, heard_at: nil} = account),
    do:
      account
      |> Ash.Changeset.for_update(:heard_from, %{}, tenant: account.site_id, context: @engine)
      |> Ash.update!()

  defp first_heard(_account), do: :ok

  defp ended(event, account, room, attrs) do
    named = %{room_id: room.id, room_name: event.room_name, from_name: event.from_name}

    row =
      event
      |> Ash.Changeset.for_update(:told, Map.merge(named, attrs), call(event))
      |> Ash.update!()

    :telemetry.execute(
      @told,
      %{ms: DateTime.diff(DateTime.utc_now(), event.inserted_at, :millisecond)},
      %{
        site_id: row.site_id,
        account_id: row.account_id,
        platform: account.platform,
        kind: row.kind,
        state: row.state,
        taken_by: row.taken_by
      }
    )

    row
  end

  @doc "The event of `row` in the words every platform shares, with its room and its handle opened."
  @spec heard(ChannelEvent.t(), ChannelAccount.t(), ChannelRoom.t()) :: Heard.t()
  def heard(row, account, room) do
    {:ok, heard} =
      %{
        event_id: row.event_id,
        site_id: row.site_id,
        account_id: row.account_id,
        platform: account.platform,
        kind: row.kind,
        room: %{
          id: room.id,
          external_id: room.external_id,
          name: room.name,
          kind: room.kind,
          thread: row.thread
        },
        from: from(row, room),
        text: row.text || "",
        alone?: row.alone?,
        command: row.command,
        press: press(row),
        message_id: row.message_id,
        reply_to: row.reply_to,
        at: row.at,
        handle: Secrets.open_handle(row.sealed_handle)
      }
      |> Heard.builder()

    heard
  end

  defp from(%{from_external_id: nil}, _room), do: nil

  defp from(row, room),
    do: %{
      external_id: row.from_external_id,
      name: row.from_name,
      bot?: row.from_bot?,
      roles: row.from_roles,
      user_id: People.user_id(row.site_id, row.account_id, row.from_external_id, room)
    }

  defp press(%{press_action: nil}), do: nil
  defp press(row), do: %{action: row.press_action, message_id: row.press_message_id}

  defp call(event), do: [tenant: event.site_id, context: @engine]
end
