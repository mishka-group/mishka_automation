# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Door do
  @moduledoc """
  What a chat platform meets at the address of an account (#48, ADR 0056): it knows whose request
  this is, keeps what it says, and answers. It starts nothing itself; what was kept is told by a job
  (`MishkaAutomation.Channels.Inbox`).

  In this order, and nothing of a request is read before it is proven:

    1. the account of the site whose address this is, or `:unknown`;
    2. at most 600 requests a minute for one address on a node, and Automation on for the site, or
       `:busy`: the platform sends it again later;
    3. `c:MishkaAutomation.Channels.Platform.verify/2`, or `:refused`. An account with no secret
       refuses everything;
    4. `c:MishkaAutomation.Channels.Platform.handshake/2`: a platform that only tests the address is
       answered;
    5. `c:MishkaAutomation.Channels.Platform.heard/2`: each event is one row
       (`MishkaAutomation.ChannelEvent`), kept before the answer. The same event again is counted and
       starts nothing. A message that is not meant for the account is kept only in a room a person
       opened for it (`MishkaAutomation.ChannelRoom`), and dropped everywhere else;
    6. `c:MishkaAutomation.Channels.Platform.answer/2`, for a platform that shows the person what it is
       answered; for any other the answer is empty.

  What came over a connection the site keeps itself (`take/3`) is proven by that connection. It goes
  through steps 2 and 5 alone, and nobody waits for an answer.

  A refused request is a line in the channel's log, with why and nothing of what it said, at most 60
  a minute for one account; the rest are only counted by the telemetry.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :arrived]` for each request to a known account, with the
      measurement `:events` (the rows it became) and the metadata `:site_id`, `:account_id`,
      `:platform` and `:result`: `:kept`, `:repeated`, `:nothing`, `:handshake`, `:refused`,
      `:unreadable` or `:busy`.
  """

  require Ash.Query
  require Logger

  alias MishkaAutomation.{ChannelAccount, ChannelEvent, ChannelRoom}
  alias MishkaAutomation.Channels.{Accounts, Secrets}
  alias MishkaAutomation.Channels.Platform.Request
  alias MishkaAutomation.Settings.Switch
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @arrived [:mishka_cms, :automation_channel, :arrived]
  @engine %{private: %{ash_oban?: true}}
  @minute 60_000
  @a_minute 600
  @lines 60

  @typedoc "What the platform is answered."
  @type answer ::
          :ok
          | {:reply, 200..299, String.t(), String.t()}
          | :unknown
          | :refused
          | :unreadable
          | {:busy, pos_integer()}

  @doc "The telemetry event of a request that reached an account, see the moduledoc."
  @spec arrived_event() :: [atom()]
  def arrived_event, do: @arrived

  @doc "Answers `request`, which reached the address of `site` for `platform` with `token`."
  @spec open(struct(), String.t(), String.t(), Request.t()) :: answer()
  def open(site, platform, token, request) do
    address = Ash.Query.filter(ChannelAccount, platform == ^platform and token == ^token)

    with {:ok, account} <- account(address, site.id),
         {:ok, module} <- Accounts.platform(account) do
      account |> allowed(module) |> answered(account, module, request, site.host)
    else
      _not_here -> :unknown
    end
  end

  @doc """
  Keeps what `request` says, which came over the connection of the account `account_id` of the site
  `site_id`: the two are the connection's own, and nothing in the request chooses them.
  """
  @spec take(String.t(), String.t(), Request.t()) ::
          :ok | :unknown | :unreadable | {:busy, pos_integer()}
  def take(site_id, account_id, request) do
    works = Ash.Query.filter(ChannelAccount, id == ^account_id and state in [:connected, :paused])

    with {:ok, account} <- account(works, site_id),
         {:ok, module} <- Accounts.platform(account) do
      case allowed(account, module) do
        {:allow, _count} -> taken(account, module, request)
        {:deny, ms} -> busy(account, ms)
      end
    else
      _not_here -> :unknown
    end
  end

  defp taken(account, module, request) do
    case module.heard(request, Accounts.value(account, module, nil)) do
      {:ok, told} -> keep_all(told, account)
      {:error, sentence} -> unreadable(account, sentence)
    end
  end

  defp account(query, site_id) do
    query
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.read_one!()
    |> case do
      nil -> :unknown
      account -> {:ok, account}
    end
  end

  # A platform that is told to come again later keeps what it has to say.
  defp allowed(account, module) do
    case Switch.on?(account.site_id) and Accounts.on?(module, account.site_id) do
      true -> RateLimitState.hit("channel_door:" <> account.id, @minute, @a_minute)
      false -> {:deny, @minute}
    end
  end

  defp busy(account, ms) do
    arrived(account, :busy)
    {:busy, ms |> div(1_000) |> max(1)}
  end

  defp answered({:deny, ms}, account, _module, _request, _host), do: busy(account, ms)

  defp answered({:allow, _count}, account, module, request, host) do
    value = Accounts.value(account, module, host)

    with :ok <- proven(module, request, value),
         :none <- shaken(module, request, value),
         {:ok, told} <- module.heard(request, value) do
      :ok = keep_all(told, account)
      said(module, request, value)
    else
      {:error, reason} when reason in [:unsigned, :wrong, :old] -> refuse(account, reason)
      {:reply, _status, _type, _body} = reply -> tested(account, reply)
      {:error, sentence} -> unreadable(account, sentence)
    end
  end

  defp proven(_module, _request, %{secrets: secrets}) when secrets == %{}, do: {:error, :wrong}
  defp proven(module, request, value), do: module.verify(request, value)

  defp shaken(module, request, value) do
    case function_exported?(module, :handshake, 2) do
      true -> module.handshake(request, value)
      false -> :none
    end
  end

  defp said(module, request, value) do
    case function_exported?(module, :answer, 2) do
      true -> module.answer(request, value)
      false -> :ok
    end
  end

  defp tested(account, reply) do
    account
    |> Ash.Changeset.for_update(:shaken, %{}, tenant: account.site_id, context: @engine)
    |> Ash.update!()

    arrived(account, :handshake)
    reply
  end

  defp keep_all(told, account),
    do: told |> meant(account) |> Enum.map(&keep/1) |> kept(account)

  # In a room a person keeps to what is meant for the account (`MishkaAutomation.ChannelRoom`,
  # `mentions_only?`), the rest is dropped before anything of it is kept.
  defp meant(told, account) do
    case for %{kind: :room, room: room} <- told, uniq: true, do: room.external_id do
      [] ->
        told

      rooms ->
        quiet = quiet(rooms, account)
        Enum.reject(told, &(&1.kind == :room and &1.room.external_id in quiet))
    end
  end

  defp quiet(rooms, account) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, tenant: account.site_id, context: @engine)
    |> Ash.Query.filter(account_id == ^account.id and external_id in ^rooms and mentions_only?)
    |> Ash.Query.select([:external_id])
    |> Ash.read!()
    |> Enum.map(& &1.external_id)
  end

  defp keep(heard) do
    ChannelEvent
    |> Ash.Changeset.for_create(:keep, row(heard), tenant: heard.site_id, context: @engine)
    |> Ash.create!()
  end

  defp row(heard) do
    %{
      account_id: heard.account_id,
      event_id: heard.event_id,
      kind: heard.kind,
      room_external_id: heard.room.external_id,
      room_name: heard.room.name,
      room_kind: heard.room.kind,
      thread: heard.room.thread,
      text: heard.text,
      alone?: heard.alone?,
      command: heard.command,
      message_id: heard.message_id,
      reply_to: heard.reply_to,
      at: heard.at,
      sealed_handle: Secrets.seal_handle(heard.handle)
    }
    |> Map.merge(by(heard.from))
    |> Map.merge(pressed(heard.press))
  end

  defp by(nil), do: %{}

  defp by(from),
    do: %{
      from_external_id: from.external_id,
      from_name: from.name,
      from_bot?: from.bot?,
      from_roles: from.roles
    }

  defp pressed(nil), do: %{}
  defp pressed(press), do: %{press_action: press.action, press_message_id: press.message_id}

  defp kept([], account), do: arrived(account, :nothing)

  defp kept(rows, account) do
    case Enum.filter(rows, &(&1.repeats == 0)) do
      [] ->
        arrived(account, :repeated)

      new ->
        if account.state != :paused,
          do: Enum.each(new, &AshOban.run_trigger(&1, :tell, tenant: &1.site_id))

        arrived(account, :kept, length(new))
    end
  end

  defp refuse(account, reason) do
    case RateLimitState.hit("channel_refused:" <> account.id, @minute, @lines) do
      {:allow, _count} -> line(account, reason)
      {:deny, _ms} -> :ok
    end

    arrived(account, :refused)
    :refused
  end

  defp line(account, reason) do
    ChannelEvent
    |> Ash.Changeset.for_create(:refuse, %{account_id: account.id, note: to_string(reason)},
      tenant: account.site_id,
      context: @engine
    )
    |> Ash.create!()
  end

  # The platform is at fault, and its sentence may quote the request: only who is named.
  defp unreadable(account, _sentence) do
    Logger.warning(
      "Automation could not read a request of the chat platform #{account.platform} for the account #{account.id}."
    )

    arrived(account, :unreadable)
    :unreadable
  end

  defp arrived(account, result, events \\ 0) do
    :telemetry.execute(@arrived, %{events: events}, %{
      site_id: account.site_id,
      account_id: account.id,
      platform: account.platform,
      result: result
    })
  end
end
