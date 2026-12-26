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
  bot writes start nothing. Who may start one is a rule of the account and the room
  (`MishkaAutomation.Channels.Rules`, `work`): who may not is told so once an hour, and the message is
  taken, so no bot answers what was meant for a workflow.

  It fires inside the job that tells the event, so nothing of the chat is ever in a job's
  arguments, and once for one event of one account, whatever a trigger's own "once". One read when
  no workflow waits.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 30}
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelRoom, Channels, Scope, Trigger}
  alias MishkaAutomation.Channels.{People, Rooms, Rules}
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @engine %{private: %{ash_oban?: true}}
  @an_hour 3_600_000
  @written [:direct, :mention, :reply, :command, :room]

  @impl true
  def call(%{heard: %{kind: kind, from: %{bot?: false}} = heard, outcome: nil} = state)
      when kind in @written do
    text = text(heard)

    case heard |> waiting() |> Enum.filter(&starts?(&1, text)) do
      [] ->
        {:reply, state}

      triggers ->
        {:reply, %{state | outcome: triggers |> may_start(heard) |> begun(heard, text)}}
    end
  end

  def call(state), do: {:reply, state}

  defp begun([], heard, _text) do
    refused(heard)
    %{by: "automation", note: "A workflow waits for it, and who wrote it may not start one."}
  end

  defp begun(triggers, heard, text),
    do: triggers |> Enum.map(&fire(&1, heard, text)) |> outcome()

  # The triggers this person may start, by the rule of the room and of its account.
  defp may_start(triggers, heard) do
    room =
      ChannelRoom
      |> Ash.Query.for_read(:engine_read, %{}, tenant: heard.site_id, context: @engine)
      |> Ash.Query.filter(id == ^heard.room.id)
      |> Ash.read_one!()
      |> Ash.load!(:account, tenant: heard.site_id, authorize?: false)

    may_start(triggers, heard, Rules.work(room.account, room))
  end

  defp may_start(triggers, _heard, "everyone"), do: triggers
  defp may_start(_triggers, _heard, "admin"), do: []

  defp may_start(triggers, heard, rule) do
    case {People.person(heard.from.user_id, heard.site_id), rule} do
      {nil, _rule} -> []
      {_person, "linked"} -> triggers
      {person, "editors"} -> Enum.filter(triggers, &Scope.may?(&1, :switch, person))
    end
  end

  # A few words why, to one person once an hour, and never for talk that was not meant for it.
  defp refused(%{kind: :room}), do: :ok

  defp refused(%{room: room, from: from} = heard) do
    key = Enum.join(["channel_refused", room.id, from.external_id], ":")

    case RateLimitState.hit(key, @an_hour, 1) do
      {:allow, _count} ->
        message = %{
          text: why(from),
          only_for: from.external_id,
          reply_to: heard.message_id,
          thread: room.thread
        }

        said = "refused:" <> hash(heard.account_id <> ":" <> heard.event_id)
        Channels.deliver(heard.site_id, room.id, message, said)

      {:deny, _wait} ->
        :ok
    end
  end

  defp why(%{user_id: nil}),
    do:
      gettext(
        "Only people who linked their account may start this. Ask an admin of the site for a link code."
      )

  defp why(_linked), do: gettext("You may not start this from here.")

  # A room nobody kept has no workflow that waits in it.
  defp waiting(%{room: %{id: nil}}), do: []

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
        "from_id" => heard.from.external_id,
        "person" => person(heard),
        "room" => Rooms.key(heard.room.id),
        "room_name" => heard.room.name,
        "message_id" => heard.message_id,
        "thread" => heard.room.thread
      }
    }

    trigger
    |> Ash.Changeset.for_update(:hear, given, tenant: trigger.site_id, context: @engine)
    |> Ash.update!()
    |> then(& &1.__metadata__.signal.outcome)
  end

  # Whom the run may read for: a room others read hears a guest (`MishkaAutomation.Channels.Asker`).
  defp person(%{room: %{kind: :direct}, from: %{user_id: id}}), do: id
  defp person(_others_read_it), do: nil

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
