# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatStarts do
  @moduledoc """
  Starts the workflows that wait for a chat message (`MishkaAutomation.TriggerType.Chat`) when one is
  told on `"automation:channel:heard"` (#48), and so takes it. A message no workflow waits for is
  left to whoever comes after: this hook runs before the bots (priority 30), since a command somebody
  set a workflow on is meant for that workflow.

  Only what a person wrote starts anything: a private message, a mention, an answer, a command, or
  any message of a room that is opened for them. A press, being added to a room and what another
  bot writes start nothing.

  It fires inside the job that tells the event, so nothing of the chat is ever in a job's
  arguments, and once for one event of one account, whatever a trigger's own "once". One read when
  no workflow waits.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 30}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomation.Trigger

  @engine %{private: %{ash_oban?: true}}
  @written [:direct, :mention, :reply, :command, :room]

  @impl true
  def call(%{heard: %{kind: kind, from: %{bot?: false}} = heard, outcome: nil} = state)
      when kind in @written do
    text = text(heard)

    case heard |> waiting() |> Enum.filter(&starts?(&1, text)) do
      [] ->
        {:reply, state}

      triggers ->
        {:reply, %{state | outcome: triggers |> Enum.map(&fire(&1, heard, text)) |> outcome()}}
    end
  end

  def call(state), do: {:reply, state}

  defp waiting(heard) do
    Trigger
    |> Ash.Query.for_read(
      :listening_in,
      %{places: [Rooms.key(heard.room.id), Rooms.account_key(heard.account_id)]},
      tenant: heard.site_id,
      context: @engine
    )
    |> Ash.read!()
  end

  defp text(%{kind: :command, command: command, text: rest}),
    do: String.trim("/" <> command <> " " <> rest)

  defp text(%{text: text}), do: text

  defp starts?(%{settings: %{"starts_with" => starts}}, text)
       when is_binary(starts) and starts != "",
       do: text |> String.downcase() |> String.starts_with?(String.downcase(starts))

  defp starts?(_trigger, _text), do: true

  defp fire(trigger, heard, text) do
    given = %{
      event_id: heard.account_id <> ":" <> hash(heard.event_id),
      once: true,
      label: said_by(heard),
      payload: %{
        "text" => text,
        "command" => heard.command,
        "rest" => heard.text,
        "from" => heard.from.name,
        "room" => Rooms.key(heard.room.id),
        "room_name" => heard.room.name,
        "message_id" => heard.message_id
      }
    }

    trigger
    |> Ash.Changeset.for_update(:hear, given, tenant: trigger.site_id, context: @engine)
    |> Ash.update!()
    |> then(& &1.__metadata__.signal.outcome)
  end

  # An event's id is the platform's, of any length up to 200; the start keeps one of its own.
  defp hash(event_id),
    do: :sha256 |> :crypto.hash(event_id) |> Base.encode16(case: :lower) |> String.slice(0, 32)

  defp said_by(%{from: from, room: room}),
    do:
      gettext("{$who} in {$room}",
        who: from.name || gettext("Somebody"),
        room: room.name || gettext("a chat")
      )
      |> MishkaCmsCore.Localized.unmark()
      |> String.slice(0, 200)

  defp outcome(ended) do
    started = Enum.count(ended, &(&1 in [:started, :queued]))
    %{by: "automation", note: note(started, length(ended))}
  end

  defp note(0, _asked), do: "A workflow waits for it, and could not start."
  defp note(1, _asked), do: "It started a workflow."
  defp note(started, _asked), do: "It started #{started} workflows."
end
