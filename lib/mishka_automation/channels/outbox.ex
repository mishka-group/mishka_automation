# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Outbox do
  @moduledoc """
  Sends what the site says in a chat, one message after the other in each room (#48,
  `MishkaAutomation.ChannelDelivery`).

  `put/4` writes the message and its job. The job claims it, which only the first unfinished
  message of a room lets it do, so two jobs, two nodes or a late one never send out of order or
  twice. Whoever ends a message starts the job of the next. No database lock is held while the
  platform is asked.

  ## How a send ends

  | The platform | The message |
  |---|---|
  | takes it | the next part, then `:sent`, and the next message of the room |
  | names a time (429) | waits that long, and so does everything after it in the room |
  | is down | is tried again after 10 seconds, then less and less often; after a day it is `:failed` |
  | refuses it | `:failed`, with the platform's sentence |
  | does not know the account any more | is tried again; after three in a row the account is `:failing`, and everything waits until a person turns it on again |
  | took it and never answered | `:uncertain`: only a person sends it again |

  Two messages to one room are at least the platform's `room_gap_ms` apart, in whole seconds.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :delivery]` each time a message was tried, with the
      measurement `:ms` since it was asked for and the metadata `:site_id`, `:account_id`,
      `:platform`, `:tries` and `:outcome`: `:sent`, `:wait`, `:down`, `:denied`, `:failed` or
      `:uncertain`. A message's text is never in it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelDelivery, ChannelRoom}
  alias MishkaAutomation.Channels.{Accounts, Message, Secrets}
  alias MishkaAutomation.Run.SiteLines

  # How soon what waits for a plugin the site switched off is looked at again.
  @off_pause 300

  @delivery [:mishka_cms, :automation_channel, :delivery]
  @engine %{private: %{ash_oban?: true}}
  @pauses [10, 30, 120, 600, 1800, 3600]
  @a_day 86_400
  @denials 3

  @typedoc "The message as it is now, or how many seconds its job waits."
  @type answer :: {:ok, ChannelDelivery.t()} | {:wait, pos_integer()}

  @doc "The telemetry event of a message that was tried, see the moduledoc."
  @spec delivery_event() :: [atom()]
  def delivery_event, do: @delivery

  @doc """
  Puts `message` in the queue of the room `room_id` of the site, once for one `key`, and answers its
  row, or a sentence when the site has no such room, or its account is not in it any more.
  """
  @spec put(String.t(), String.t(), Message.t(), String.t(), String.t() | nil) ::
          {:ok, ChannelDelivery.t()} | {:error, String.t()}
  def put(site_id, room_id, message, key, edits_id \\ nil) do
    with {:ok, room} <- room(site_id, room_id) do
      attrs = %{
        account_id: room.account_id,
        room_id: room.id,
        key: key,
        edits_id: edits_id,
        message: Message.kept(message),
        sealed_handle: Secrets.seal_handle(message.handle)
      }

      delivery =
        ChannelDelivery
        |> Ash.Changeset.for_create(:put, attrs, tenant: site_id, context: @engine)
        |> Ash.create!()

      start(delivery)
      {:ok, delivery}
    end
  end

  @doc """
  Puts `message` in the queue as another text for the message with the key `of_key` in that room,
  which is left as it is when it never arrived, or answers a sentence when it was never asked for.
  """
  @spec change(String.t(), String.t(), String.t(), Message.t(), String.t()) ::
          {:ok, ChannelDelivery.t()} | {:error, String.t()}
  def change(site_id, room_id, of_key, message, key) do
    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(room_id == ^room_id and key == ^of_key)
    |> Ash.Query.select([:id])
    |> Ash.read_one!()
    |> case do
      nil -> {:error, gettext("This message is not kept any more.")}
      %{id: id} -> put(site_id, room_id, message, key, id)
    end
  end

  defp room(site_id, room_id) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(id == ^room_id)
    |> Ash.read_one()
    |> case do
      {:ok, %{out_at: nil} = room} -> {:ok, room}
      {:ok, %{}} -> {:error, gettext("The chat account is not in this room any more.")}
      _none -> {:error, gettext("This site has no such chat room.")}
    end
  end

  defp start(%{state: :queued} = delivery),
    do: AshOban.run_trigger(delivery, :send, tenant: delivery.site_id)

  defp start(_ended), do: :ok

  @doc "Sends what waits for `account`, which goes on again, now, whatever time it waited for."
  @spec go_on(MishkaAutomation.ChannelAccount.t()) :: :ok
  def go_on(%{id: id, site_id: site_id}) do
    options = [
      tenant: site_id,
      context: @engine,
      strategy: :atomic,
      return_records?: true,
      return_errors?: true
    ]

    # Only the first message of a room waits for a time, so these are few. Their jobs come now.
    %{records: waited} =
      ChannelDelivery
      |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
      |> Ash.Query.filter(account_id == ^id and state == :queued and not is_nil(send_after))
      |> Ash.bulk_update!(:go_on, %{}, options)

    AshOban.run_triggers(waited, :send, tenant: site_id, scheduled_at: DateTime.utc_now())
    AshOban.schedule(ChannelDelivery, :send)
    :ok
  end

  @doc "Sends `delivery` when it is its turn. See the moduledoc."
  @spec send(ChannelDelivery.t()) :: answer()
  def send(delivery) do
    delivery =
      Ash.load!(delivery, [:account, :room, :edits], tenant: delivery.site_id, authorize?: false)

    with {:ok, platform} <- Accounts.platform(delivery.account),
         true <- Accounts.on?(platform, delivery.site_id),
         0 <- gap(delivery, platform.info().room_gap_ms),
         {:ok, claimed} <- claim(delivery) do
      account = Accounts.value(delivery.account, platform, nil)
      claimed = %{claimed | account: delivery.account, room: delivery.room}

      claimed.message
      |> Message.stored(Secrets.open_handle(claimed.sealed_handle))
      |> platform.render(account)
      |> said(claimed, delivery.edits, platform, account)
    else
      :error -> down(delivery, gettext("This chat platform is not here."))
      false -> waits(delivery, :wait, @off_pause, %{note: gettext("Its plugin is off here.")})
      :not_its_turn -> {:ok, delivery}
      seconds when is_integer(seconds) -> {:wait, seconds}
    end
  end

  defp said(rendered, %{edits_id: nil} = delivery, _none, platform, account) do
    rendered
    |> Enum.drop(length(delivery.message_ids))
    |> parts(delivery, &platform.send(&1, delivery.room.external_id, account))
  end

  # Another text for a message: its last part, the one with the buttons.
  defp said(rendered, delivery, edited, platform, account) do
    case {edited && List.last(edited.message_ids), platform.info().edits?} do
      {id, true} when is_binary(id) ->
        parts(
          [List.last(rendered)],
          delivery,
          &platform.edit(&1, delivery.room.external_id, id, account)
        )

      _never_arrived ->
        ended(delivery, :sent, %{state: :sent, note: gettext("There was no message to change.")})
    end
  end

  # Only the first unfinished message of a room is claimed; who ends that one starts the next.
  defp claim(delivery) do
    delivery
    |> Ash.Changeset.for_update(:claim, %{}, call(delivery))
    |> Ash.update()
    |> case do
      {:ok, claimed} -> {:ok, claimed}
      {:error, %{errors: [%Ash.Error.Changes.StaleRecord{} | _]}} -> :not_its_turn
      {:error, error} -> raise error
    end
  end

  defp gap(_delivery, 0), do: 0

  defp gap(%{room_id: room_id} = delivery, ms) do
    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, call(delivery))
    |> Ash.Query.filter(room_id == ^room_id and not is_nil(sent_at))
    |> Ash.max!(:sent_at, call(delivery))
    |> case do
      nil -> 0
      sent_at -> (ms - DateTime.diff(DateTime.utc_now(), sent_at, :millisecond)) |> seconds()
    end
  end

  defp seconds(ms) when ms <= 0, do: 0
  defp seconds(ms), do: ceil(ms / 1_000)

  defp parts([], delivery, _send), do: ended(delivery, :sent, %{state: :sent, note: nil})

  defp parts([part | rest], delivery, send) do
    case send.(part) do
      {:ok, id} -> delivery |> took(id, rest) |> then(&parts(rest, &1, send))
      {:wait, seconds} -> waits(delivery, :wait, seconds, %{})
      {:down, sentence} -> down(delivery, sentence)
      {:denied, sentence} -> denied(delivery, sentence)
      {:refused, sentence} -> ended(delivery, :failed, %{state: :failed, note: sentence})
      {:uncertain, why} -> ended(delivery, :uncertain, %{state: :uncertain, note: why})
    end
  end

  # The parts taken are kept as they go, so what is tried again goes on where it stopped.
  defp took(delivery, id, []), do: %{delivery | message_ids: delivery.message_ids ++ [id]}

  defp took(delivery, id, _more),
    do: write(delivery, :part, %{message_ids: delivery.message_ids ++ [id]})

  defp down(delivery, sentence) do
    since = delivery.down_since || DateTime.utc_now()

    case DateTime.diff(DateTime.utc_now(), since) >= @a_day do
      true -> ended(delivery, :failed, %{state: :failed, note: sentence})
      false -> waits(delivery, :down, pause(delivery), %{note: sentence, down_since: since})
    end
  end

  defp pause(%{tries: tries}), do: Enum.at(@pauses, tries, List.last(@pauses))

  # The platform does not know the account's secret: a few such answers in a row hold the account.
  defp denied(%{account: account} = delivery, sentence) do
    refusals = account.refusals + 1

    attrs =
      if refusals >= @denials,
        do: %{refusals: refusals, state: :failing, failure: sentence},
        else: %{refusals: refusals}

    spoken(account, attrs)
    if attrs[:state] == :failing, do: SiteLines.channel(:failing, delivery, sentence)
    waits(delivery, :denied, pause(delivery), %{note: sentence})
  end

  defp waits(delivery, outcome, seconds, attrs) do
    attrs =
      Map.merge(attrs, %{
        state: :queued,
        send_after: DateTime.add(DateTime.utc_now(), seconds),
        tries: delivery.tries + 1
      })

    delivery |> write(:ended, attrs) |> tried(delivery.account, outcome)
    {:wait, seconds}
  end

  defp ended(%{account: account} = delivery, outcome, attrs) do
    if outcome == :sent and account.refusals > 0, do: spoken(account, %{refusals: 0})

    row = write(delivery, :ended, Map.merge(attrs, %{send_after: nil, down_since: nil}))
    tried(row, account, outcome)
    not_taken(row, outcome)
    next(row)
    {:ok, row}
  end

  defp not_taken(row, :failed), do: SiteLines.channel(:refused, row, row.note)
  defp not_taken(row, :uncertain), do: SiteLines.channel(:uncertain, row, nil)
  defp not_taken(_row, _taken), do: :ok

  # An account a person held or ended meanwhile stays as they left it.
  defp spoken(account, attrs) do
    account
    |> Ash.Changeset.for_update(:spoken_with, attrs, call(account))
    |> Ash.update()
  end

  defp write(delivery, action, attrs) do
    row =
      delivery
      |> Ash.Changeset.for_update(
        action,
        Map.put_new(attrs, :message_ids, delivery.message_ids),
        call(delivery)
      )
      |> Ash.update!()

    %{row | account: delivery.account, room: delivery.room}
  end

  defp next(%{room_id: room_id} = delivery) do
    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, call(delivery))
    |> Ash.Query.filter(room_id == ^room_id and state == :queued)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> case do
      nil -> :ok
      waiting -> start(waiting)
    end
  end

  defp tried(row, account, outcome) do
    :telemetry.execute(
      @delivery,
      %{ms: DateTime.diff(DateTime.utc_now(), row.inserted_at, :millisecond)},
      %{
        site_id: row.site_id,
        account_id: row.account_id,
        platform: account.platform,
        tries: row.tries,
        outcome: outcome
      }
    )
  end

  defp call(row), do: [tenant: row.site_id, context: @engine]
end
